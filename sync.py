#!/usr/bin/env python3
"""Synchronize allow-listed upstream APT binaries; never run package scripts."""
import argparse, bz2, gzip, hashlib, html, io, json, lzma, os, re, subprocess, tarfile, tempfile
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path, PurePosixPath
import youmod_changelog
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

def rewrite_control(src, dest, text):
    original_text=control_text(src).decode()
    if text.rstrip()==original_text.rstrip():
        dest.write_bytes(src.read_bytes())
        return False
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
                    if payload.decode().strip() != original_text.strip(): raise ValueError("control mismatch")
                    payload = (text.rstrip()+"\n").encode()
                    member.size = len(payload)
                    count += 1
                writer.addfile(member, io.BytesIO(payload) if payload is not None else None)
        if count != 1: raise ValueError("control file absent or duplicated")
        control_path.write_bytes(compress(new.getvalue()))
        subprocess.run(["ar", "rcD", str(dest.resolve()), *members], cwd=work, check=True)
        after = subprocess.check_output(["ar", "p", str(dest), members[2]])
        if after != (work/members[2]).read_bytes(): raise ValueError("data archive changed")
    print("Modified only control metadata; data archive byte-for-byte unchanged.")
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

def release_info(config, fixture=None):
    repo=config["source_repo"]
    if fixture:
        release=fixture["release"]; src=fixture["source_commit"]
    else:
        release=json.loads(read_url(f"https://api.github.com/repos/{repo}/releases/latest",api=True))
        tag=release["tag_name"]
        if not re.fullmatch(r"v?[0-9]+(?:\.[0-9]+){1,4}",tag): raise ValueError("unrecognized stable tag")
        j=json.loads(read_url(f"https://api.github.com/repos/{repo}/commits/{tag}",api=True))
        src=j["sha"]
    tag=release["tag_name"]
    if release.get("draft") or release.get("prerelease") or not SHA.fullmatch(src) or not re.fullmatch(r"v?[0-9]+(?:\.[0-9]+){1,4}",tag):
        raise ValueError("unverified source release")
    ver=tag.lstrip("v")
    name=f"{config['package']}_{ver}_{config['architecture']}.deb"
    matches=[a for a in release.get("assets",[]) if a.get("name")==name]
    if len(matches)!=1: raise ValueError("missing or ambiguous release DEB")
    asset=matches[0]
    url=f"https://github.com/{repo}/releases/download/{tag}/{name}"
    if asset.get("browser_download_url")!=url or not re.fullmatch(r"sha256:[0-9a-f]{64}",asset.get("digest") or ""):
        raise ValueError("upstream release digest/URL unavailable")
    return src, tag, {"Package":config["package"],"Architecture":config["architecture"],"Version":ver,
                     "SHA256":asset["digest"].split(":",1)[1],"Size":asset["size"],"url":url}

def sync(config, out, override=None, fixture=None):
    package=config["package"]; arch=config["architecture"]
    if not PKG.fullmatch(package) or arch!="iphoneos-arm64": raise ValueError("unexpected package or architecture")
    mode=config["type"]
    if mode=="github-flat-repo":
        deploy, src=source_info(config,override)
        rows=list(records(raw(config["deployment_repo"],deploy,"Packages")))
        matches=[x for x in rows if x.get("Package")==package and x.get("Architecture")==arch]
        if len(matches)!=1: raise ValueError("missing or ambiguous expected rootless package")
        entry=matches[0]
        path=entry["Filename"]
        if not re.fullmatch(r"debs/[A-Za-z0-9_.+~-]+\.deb",path): raise ValueError("invalid upstream path")
        data=raw(config["deployment_repo"],deploy,path)
    elif mode=="github-release":
        src,deploy,entry=release_info(config,fixture)
        data=read_url(entry["url"])
    else: raise ValueError("unsupported source adapter")
    v=entry["Version"]; expected_sha=entry["SHA256"]
    if not VER.fullmatch(v) or not re.fullmatch(r"[0-9a-f]{64}",expected_sha): raise ValueError("invalid upstream version/digest")
    if len(data)!=int(entry["Size"]) or digest(data)!=expected_sha: raise ValueError("upstream checksum/size mismatch")
    license_data=raw(config["source_repo"],src,"LICENSE")
    if config["license"]!="GPL-3.0" or b"GNU GENERAL PUBLIC LICENSE" not in license_data or b"Version 3" not in license_data:
        raise ValueError("expected upstream license could not be verified")
    with tempfile.TemporaryDirectory() as td:
        original=Path(td)/"original.deb"; original.write_bytes(data)
        original_text=control_text(original).decode()
        ctl=list(records(original_text.encode()))[0]
        for key in ("Package","Architecture","Version"):
            if ctl[key]!=entry[key]: raise ValueError("control and package index mismatch: "+key)
        text=original_text
        product=v
        expected_version=v
        if config.get("repair_known_youmod_metadata",False):
            text,n=re.subn(r"(?m)^(Depends: [^\n]*?firmware \(>= 15\.0\))(?=X-YouMod-Product-Version: [^\n]+$)",r"\1\n",text)
            if n not in (0,1): raise ValueError("unexpected dependency repair count")
            source_control=list(records(raw(config["source_repo"],src,"control")))[0]
            product=source_control["Version"]
            if not re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,4}",product): raise ValueError("unknown YouMod product version format")
            m=re.fullmatch(r"(\d{4})\.(\d{1,2})\.(\d{1,2})-(\d+)",v)
            if not m: raise ValueError("unknown YouMod build number format")
            # Upstream switched from 2026.12.31-1 to unpadded 2027.1.1-1.
            date=datetime(int(m[1]),int(m[2]),int(m[3])).strftime("%Y%m%d")
            expected_version=f"1:{product}+{date}.{m[4]}"
            text,n=re.subn(r"(?m)^Version: "+re.escape(v)+r"$","Version: "+expected_version,text)
            if n!=1: raise ValueError("original version mismatch")
            text,n=re.subn(r"(?m)^Name: YouMod$","Name: YouMod "+product,text)
            if n!=1: raise ValueError("original display name mismatch")
            # APT epoch makes product-first versions newer than the old numeric date.
            subprocess.run(["dpkg","--compare-versions",expected_version,"gt",v+"+mirror1"],check=True)
        candidate=Path(td)/"candidate.deb"
        repaired=rewrite_control(original,candidate,text)
        c=list(records(control_text(candidate)))[0]
        if c["Package"]!=package or c["Architecture"]!=arch or c["Version"]!=expected_version:
            raise ValueError("unexpected published control metadata")
        if "X-YouMod-Product-Version:" in c.get("Depends",""): raise ValueError("malformed Depends")
        target=out/"debs"/f"{package}_{c['Version'].replace(':','_')}_{arch}.deb"
        target.parent.mkdir(exist_ok=True)
        target.write_bytes(candidate.read_bytes())
        license_name=f"{package}-LICENSE.txt"
        (out/license_name).write_bytes(license_data)
        return {"name":config["name"],"package":package,"architecture":arch,
                "upstream_version":v,"product_version":product,"version":c["Version"],"source_repo":config["source_repo"],
                "source_commit":src,"deployment_commit":deploy,"original_sha256":expected_sha,
                "published_sha256":digest(target.read_bytes()),"file":str(target.relative_to(out)),
                "metadata_repaired":repaired,"license_file":license_name,
                "source_url":f"https://github.com/{config['source_repo']}/tree/{src}",
                "source_archive":f"https://github.com/{config['source_repo']}/archive/{src}.tar.gz"}



def local_custom(out, folder, expected, source_root):
    # Binaries from isolated macOS builds, never from an arbitrary upload.
    folder=Path(folder)
    path=folder/"manifest.json"
    if not path.exists():
        if folder.exists() and list(folder.glob("*.deb")):
            raise ValueError("PoC DEBs present without validated build manifest")
        return []
    entries=json.loads(path.read_text())
    if len(entries)!=len(expected) or {e["package"] for e in entries}!=set(expected):
        raise ValueError("unexpected local PoC package list")
    result=[]
    for e in entries:
        package=e["package"]; name=expected[package]; ver=e["version"]; sha=e["sha256"]; src=e["source_commit"]
        if not VER.fullmatch(ver) or not re.fullmatch(r"\d+\.\d+\.\d+(?:~(?:poc|beta)\d+)?",ver) or not re.fullmatch(r"[0-9a-f]{64}",sha) or not SHA.fullmatch(src):
            raise ValueError("unexpected PoC version, hash or source")
        filename=f"{package}_{ver}_iphoneos-arm64.deb"
        if e["file"]!=filename: raise ValueError("unexpected PoC filename")
        data=(folder/filename).read_bytes()
        if len(data)>MAX_BYTES or digest(data)!=sha: raise ValueError("PoC DEB hash mismatch")
        c=list(records(control_text(folder/filename)))[0]
        if (c["Package"],c["Version"],c["Architecture"])!=(package,ver,"iphoneos-arm64"):
            raise ValueError("incorrect PoC control metadata")
        target=out/"debs"/filename
        target.parent.mkdir(exist_ok=True); target.write_bytes(data)
        notice=f"{package}-SOURCE-NOTICE.txt"
        source_path=source_root.format(name=name)
        (out/notice).write_text("Early release. Compiled and package-validated; latest changes require physical-device validation. Source: https://github.com/rufwao/apt-mirror/tree/"+src+"/"+source_path+"\n")
        result.append({"name":c["Name"] if c["Name"] in {name,name+" (Experimental PoC)"} else name,"package":package,"architecture":"iphoneos-arm64",
                       "upstream_version":ver,"product_version":ver,"version":ver,"source_repo":"rufwao/apt-mirror",
                       "source_commit":src,"deployment_commit":src,"original_sha256":sha,"published_sha256":sha,
                       "file":str(target.relative_to(out)),"metadata_repaired":False,"license_file":notice,
                       "source_url":f"https://github.com/rufwao/apt-mirror/tree/{src}/{source_path}",
                       "source_archive":f"https://github.com/rufwao/apt-mirror/archive/{src}.tar.gz","experimental":True})
    return result

def local_poc(out):
    return local_custom(out, "poc-debs", {"com.rufwao.dockfit":"DockFit","com.rufwao.ccexit":"CCExit"}, "tweak-poc/{name}") + local_custom(
        out, "shuffle-debs", {"com.rufwao.photoshufflefix":"PhotoShuffleFix"}, "photo-shuffle") + local_custom(
        out, "xmcontrol-debs", {"com.rufwao.xmcontrol":"XMControl"}, "xmcontrol")

def index(out, manifest, previous_youmod=None):
    packages=subprocess.check_output(["dpkg-scanpackages","--multiversion","debs","/dev/null"],cwd=out)
    depiction_url=youmod_changelog.prepare(out,manifest,previous_youmod,read_url)
    packages=youmod_changelog.add_index_field(packages,depiction_url)
    rows=list(records(packages))
    if len(rows)!=len(manifest): raise ValueError("wrong package count")
    for m in manifest:
        p=next(r for r in rows if r["Package"]==m["package"])
        if p["Version"]!=m["version"] or p["Architecture"]!=m["architecture"] or p["SHA256"]!=m["published_sha256"]:
            raise ValueError("generated index not consistent")
    (out/"Packages").write_bytes(packages)
    (out/"Packages.gz").write_bytes(gzip.compress(packages,mtime=0))
    (out/"Packages.bz2").write_bytes(bz2.compress(packages))
    lines=["Origin: 00 My Repo","Label: 00 My Repo","Suite: stable","Codename: ios",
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
    markup=["<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><h1>00 My Repo</h1>",
            "<p>Unofficial mirror; not affiliated with the original authors. Copy this page's URL into Sileo. Rootless only.</p>"]
    for m in manifest:
        notice_label="PoC notice" if m.get("experimental") else "GPL license"
        markup.append(f"<h2>{html.escape(m['name'])} {html.escape(m['version'])}</h2><p><a href='{html.escape(m['file'])}'>DEB</a> | <a href='{html.escape(m['source_url'])}'>Exact upstream source commit</a> | <a href='{html.escape(m['source_archive'])}'>Source archive</a> | <a href='{html.escape(m['license_file'])}'>{notice_label}</a></p>")
        if m["metadata_repaired"]: markup.append("<p>Metadata-only modification: repaired malformed dependency metadata when needed and set a product-first sortable version/name; original data archive unchanged.</p>")
    (out/"index.html").write_text("\n".join(markup)+"\n")

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--output",default="site")
    p.add_argument("--config",default="sources.json")
    p.add_argument("--test-pinned",nargs=2,metavar=("DEPLOY_SHA","SOURCE_SHA"),help="local verification only")
    p.add_argument("--test-release-fixture", type=Path, help="local verification only")
    args=p.parse_args()
    out=Path(args.output).resolve()
    if out.exists(): raise SystemExit("output must be a new directory (prevents partial replacement)")
    out.mkdir(parents=True)
    cfg=json.loads(Path(args.config).read_text())
    manifest=[]
    for c in cfg["sources"]:
        fixture=json.loads(args.test_release_fixture.read_text()) if args.test_release_fixture and c["type"]=="github-release" else None
        manifest.append(sync(c,out,args.test_pinned,fixture))
    manifest.extend(local_poc(out))
    state=Path("sync-state.json")
    previous={}
    if state.exists():
        previous={m["package"]:m for m in json.loads(state.read_text())["packages"]}
        old={k:m["version"] for k,m in previous.items()}
        for m in manifest:
            if m["package"] in old:
                # One narrowly authorized emergency rollback: beta3 caused a device Safe Mode loop.
                # No other downgrade (including a different binary of these versions) is accepted.
                prev=previous[m["package"]]
                withdrawn=(m["package"]=="com.rufwao.xmcontrol" and prev["version"]=="0.1.0~beta3" and prev["published_sha256"]=="24976ec182d283907b7c1b9f58b0ab2efdcab9aa4a3c7a7a0079625994bcc7d6" and m["version"]=="0.1.0~beta2" and m["published_sha256"]=="43b394fffa57d353c8e79bf609f0caa551c14574aa64a08bc687756624062e08")
                if not withdrawn:
                    subprocess.run(["dpkg","--compare-versions",m["version"],"ge",old[m["package"]]],check=True)
    index(out,manifest,previous.get(youmod_changelog.PACKAGE))
    print(json.dumps(manifest,indent=2))
if __name__=="__main__": main()
