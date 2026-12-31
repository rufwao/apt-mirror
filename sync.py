#!/usr/bin/env python3
"""Synchronize allow-listed upstream APT binaries; never run package scripts."""
import argparse, bz2, gzip, hashlib, html, io, json, lzma, os, re, subprocess, tarfile, tempfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path, PurePosixPath
from urllib.request import Request, urlopen

SHA = re.compile(r"^[a-f0-9]{40}$")
PKG = re.compile(r"^[a-z0-9][a-z0-9+.-]+$")
VER = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9.+:~_-]*$")
MAX_BYTES = 64 * 1024 * 1024

def read_url(url, api=False):
    headers = {"User-Agent": "apt-mirror-sync"}
    if api and os.environ.get("GH_TOKEN"):
        headers["Authorization"] = "Bearer " + os.environ["GH_TOKEN"]
    with urlopen(Request(url, headers=headers), timeout=45) as r:
        data = r.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES: raise ValueError("download exceeds size limit")
        return data

def raw(repo, sha, path):
    return read_url(f"https://raw.githubusercontent.com/{repo}/{sha}/{path}")

def digest(data, algorithm="sha256"):
    return hashlib.new(algorithm, data).hexdigest()

def records(data):
    for block in re.split(r"\r?\n\s*\r?\n", data.decode("utf-8").strip()):
        out = {}
        key = None
        for line in block.splitlines():
            if line.startswith((" ", "\t")) and key:
                out[key] += "\n" + line
            else:
                key, val = line.split(":", 1)
                if key in out: raise ValueError("duplicate metadata key: " + key)
                out[key] = val.lstrip()
        if out: yield out

def control_text(deb):
    return subprocess.check_output(["dpkg-deb", "-f", str(deb)])

def repair(src, dest, expected, allowed):
    original = control_text(src)
    text = original.decode()
    old = text
    if allowed:
        text, n = re.subn(r"(?m)^(Depends: [^\n]*?firmware \(>= 15\.0\))(?=X-YouMod-Product-Version: [^\n]+$)", r"\1\n", text)
    else: n = 0
    if not n:
        dest.write_bytes(src.read_bytes())
        return False
    if n != 1: raise ValueError("unexpected number of metadata repairs")
    text, n = re.subn(r"(?m)^Version: "+re.escape(expected["Version"])+r"$", "Version: "+expected["Version"]+"+mirror1", text)
    if n != 1: raise ValueError("original version mismatch")
    members = subprocess.check_output(["ar", "t", str(src)], text=True).splitlines()
    if len(members) != 3 or members[0] != "debian-binary" or not members[1].startswith("control.tar.") or not members[2].startswith("data.tar."):
        raise ValueError("unknown/signed archive layout; refusing metadata repair")
    with tempfile.TemporaryDirectory() as td:
        work = Path(td)
        for m in members:
            (work/m).write_bytes(subprocess.check_output(["ar", "p", str(src), m]))
        control_path = work/members[1]
        # Known upstream format; fail closed on a future unknown format.
        compress = {"control.tar.gz":lambda b:gzip.compress(b,mtime=0),"control.tar.xz":lzma.compress,"control.tar.bz2":bz2.compress,"control.tar":lambda b:b}.get(members[1])
        if not compress: raise ValueError("unsupported control compression")
        new = io.BytesIO()
        count = 0
        with tarfile.open(control_path, "r:*") as t, tarfile.open(fileobj=new, mode="w") as writer:
            for member in t:
                payload = t.extractfile(member).read() if member.isfile() else None
                if member.name.lstrip("./") == "control" and member.isfile():
                    if payload.decode().strip() != old.strip(): raise ValueError("control mismatch")
                    payload = (text.rstrip()+"\n").encode()
                    member.size = len(payload)
                    count += 1
                writer.addfile(member, io.BytesIO(payload) if payload is not None else None)
        if count != 1: raise ValueError("control file absent or duplicated")
        control_path.write_bytes(compress(new.getvalue()))
        subprocess.run(["ar", "rcD", str(dest.resolve()), *members], cwd=work, check=True)
        after = subprocess.check_output(["ar", "p", str(dest), members[2]])
        if after != (work/members[2]).read_bytes(): raise ValueError("data archive changed")
    print("Repaired only control metadata; data archive byte-for-byte unchanged.")
    return True

def source_info(config, override):
    repo=config["deployment_repo"]
    if override:
        deploy, src = override
    else:
        j=json.loads(read_url(f"https://api.github.com/repos/{repo}/commits/{config['branch']}",api=True))
        deploy=j["sha"]
        msg=j["commit"]["message"]
        m=re.fullmatch(r"deploy: "+re.escape(config["source_repo"])+r"@([a-f0-9]{40})\s*",msg)
        if not m: raise ValueError("cannot establish exact corresponding source commit")
        src=m[1]
    if not SHA.fullmatch(deploy) or not SHA.fullmatch(src): raise ValueError("invalid commit id")
    return deploy,src

def sync(config, out, override=None):
    deploy, src = source_info(config, override)
    package=config["package"]; arch=config["architecture"]
    if not PKG.fullmatch(package) or arch != "iphoneos-arm64": raise ValueError("unexpected package or architecture")
    rows=list(records(raw(config["deployment_repo"],deploy,"Packages")))
    matches=[x for x in rows if x.get("Package")==package and x.get("Architecture")==arch]
    if len(matches)!=1: raise ValueError("missing or ambiguous expected rootless package")
    entry=matches[0]
    v=entry["Version"]; path=entry["Filename"]
    if not VER.fullmatch(v) or not re.fullmatch(r"debs/[A-Za-z0-9_.+~-]+\.deb",path): raise ValueError("invalid upstream version or path")
    expected_sha=entry["SHA256"]
    data=raw(config["deployment_repo"],deploy,path)
    if len(data)!=int(entry["Size"]) or digest(data)!=expected_sha: raise ValueError("upstream checksum/size mismatch")
    license_data=raw(config["source_repo"],src,"LICENSE")
    if config["license"]!="GPL-3.0" or b"GNU GENERAL PUBLIC LICENSE" not in license_data or b"Version 3" not in license_data:
        raise ValueError("expected upstream license could not be verified")
    with tempfile.TemporaryDirectory() as td:
        original=Path(td)/"original.deb"; original.write_bytes(data)
        ctl=list(records(control_text(original)))[0]
        for key in ("Package","Architecture","Version"):
            if ctl[key]!=entry[key]: raise ValueError("control and package index mismatch: "+key)
        candidate=Path(td)/"candidate.deb"
        repaired=repair(original,candidate,entry,config.get("repair_known_youmod_metadata",False))
        c=list(records(control_text(candidate)))[0]
        if c["Package"]!=package or c["Architecture"]!=arch or c["Version"]!=(v+"+mirror1" if repaired else v):
            raise ValueError("unexpected published control metadata")
        if "X-YouMod-Product-Version:" in c.get("Depends",""): raise ValueError("malformed Depends")
        target=out/"debs"/f"{package}_{c['Version']}_{arch}.deb"
        target.parent.mkdir(exist_ok=True)
        target.write_bytes(candidate.read_bytes())
        license_name=f"{package}-LICENSE.txt"
        (out/license_name).write_bytes(license_data)
        return {"name":config["name"],"package":package,"architecture":arch,
                "upstream_version":v,"version":c["Version"],"source_repo":config["source_repo"],
                "source_commit":src,"deployment_commit":deploy,"original_sha256":expected_sha,
                "published_sha256":digest(target.read_bytes()),"file":str(target.relative_to(out)),
                "metadata_repaired":repaired,"license_file":license_name,
                "source_url":f"https://github.com/{config['source_repo']}/tree/{src}",
                "source_archive":f"https://github.com/{config['source_repo']}/archive/{src}.tar.gz"}

def index(out, manifest):
    packages=subprocess.check_output(["dpkg-scanpackages","--multiversion","debs","/dev/null"],cwd=out)
    rows=list(records(packages))
    if len(rows)!=len(manifest): raise ValueError("wrong package count")
    for m in manifest:
        p=next(r for r in rows if r["Package"]==m["package"])
        if p["Version"]!=m["version"] or p["Architecture"]!=m["architecture"] or p["SHA256"]!=m["published_sha256"]:
            raise ValueError("generated index not consistent")
    (out/"Packages").write_bytes(packages)
    (out/"Packages.gz").write_bytes(gzip.compress(packages,mtime=0))
    (out/"Packages.bz2").write_bytes(bz2.compress(packages))
    lines=["Origin: Personal APT Mirror","Label: Personal APT Mirror","Suite: stable","Codename: ios",
           "Architectures: iphoneos-arm64","Components: main","Description: Unofficial metadata-validated rootless mirror",
           "Date: "+format_datetime(datetime.now(timezone.utc),usegmt=True)]
    for field, algorithm in [("MD5Sum","md5"),("SHA256","sha256")]:
        lines.append(field+":")
        for filename in ("Packages","Packages.gz","Packages.bz2"):
            data=(out/filename).read_bytes()
            lines.append(f" {digest(data,algorithm)} {len(data):16d} {filename}")
    (out/"Release").write_text("\n".join(lines)+"\n")
    (out/".nojekyll").touch()
    (out/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
    markup=["<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><h1>Personal APT mirror</h1>",
            "<p>Unofficial mirror; not affiliated with the original authors. Copy this page's URL into Sileo. Rootless only.</p>"]
    for m in manifest:
        markup.append(f"<h2>{html.escape(m['name'])} {html.escape(m['version'])}</h2><p><a href='{html.escape(m['file'])}'>DEB</a> | <a href='{html.escape(m['source_url'])}'>Exact upstream source commit</a> | <a href='{html.escape(m['source_archive'])}'>Source archive</a> | <a href='{html.escape(m['license_file'])}'>GPL license</a></p>")
        if m["metadata_repaired"]: markup.append("<p>Metadata-only modification: split malformed Depends field and tagged the package version; original data archive unchanged.</p>")
    (out/"index.html").write_text("\n".join(markup)+"\n")

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--output",default="site")
    p.add_argument("--config",default="sources.json")
    p.add_argument("--test-pinned",nargs=2,metavar=("DEPLOY_SHA","SOURCE_SHA"),help="local verification only")
    args=p.parse_args()
    out=Path(args.output).resolve()
    if out.exists(): raise SystemExit("output must be a new directory (prevents partial replacement)")
    out.mkdir(parents=True)
    cfg=json.loads(Path(args.config).read_text())
    manifest=[]
    for c in cfg["sources"]:
        if c["type"]!="github-flat-repo": raise ValueError("unsupported source adapter")
        manifest.append(sync(c,out,args.test_pinned))
    index(out,manifest)
    print(json.dumps(manifest,indent=2))
if __name__=="__main__": main()
