"""Native Sileo depiction; compare exactly the source commits that were distributed."""
import json
import re
from pathlib import PurePosixPath

PACKAGE = "dev.water888.youmod"
REPO = "Tonwalter888/YouMod"
SITE = "https://rufwao.github.io/apt-mirror/"
SHA = re.compile(r"^[0-9a-f]{40}$")
# First changelog baseline: the previous actually published mirror build.
INITIAL_BASE = {"version": "1:2.1+20261231.1",
                "source_commit": "33e7ed6f559f852d77d41adbca3a727a2a6236e4"}
LABELS = {
    "same": ("再ビルド・ソース同一", "前回配布時とソースcommitが同じです。ビルド結果まで同じとは限りません。"),
    "maintenance": ("ビルド・配布関連のみ", "確認できた変更ファイルはビルド、配布、補助ツール、文書に限られます。実機の差は未検証です。"),
    "docs": ("文書変更のみ", "確認できた変更は文書だけです。機能追加は確認されていません。"),
    "code": ("実装・設定の変更あり", "コードまたは設定に変更があります。下のコミット概要を確認してください。実機での効果は未検証です。"),
    "unknown": ("更新内容を確認できず", "差分の取得または検証ができませんでした。変更なしとは判断できません。"),
}
def clean(s, n=180):
    return "".join(c for c in str(s).splitlines()[0][:n] if c.isprintable()) if str(s).splitlines() else ""

def path_kind(path):
    p = PurePosixPath(path)
    if p.parts and p.parts[0] in ("docs",) or p.suffix.lower() in (".md", ".rst") or p.name in ("LICENSE", "COPYING"):
        return "docs"
    if p.parts and p.parts[0] in (".github", "tools", "scripts") or path in ("control", "Makefile", ".gitignore"):
        return "maintenance"
    return "code"

def entry(current, base, read_url):
    head=current["source_commit"]
    result={"version":current["version"],"upstream_version":current["upstream_version"],
            "product_version":current["product_version"],"source_commit":head,
            "original_sha256":current["original_sha256"],"base_version":base.get("version",""),
            "base_commit":base.get("source_commit",""),"kind":"unknown","commits":[],"files":[]}
    prev = result["base_commit"]
    if not SHA.fullmatch(prev) or not SHA.fullmatch(head):
        return result
    if prev == head:
        result["kind"]="same"
        return result
    try:
        data=json.loads(read_url(f"https://api.github.com/repos/{REPO}/compare/{prev}...{head}",api=True))
        files=data.get("files",[])
        commits=data.get("commits",[])
        # GitHub compare truncates the file list at 300 and the commit list at 250.
        if data.get("status")!="ahead" or not files or len(files)>=300 or len(commits)!=data.get("total_commits") or len(commits)>=250:
            return result
        paths=[f["filename"] for f in files]+[f["previous_filename"] for f in files if f.get("previous_filename")]
        kinds={path_kind(p) for p in paths}
        result["kind"]="code" if "code" in kinds else ("maintenance" if "maintenance" in kinds else "docs")
        result["files"]=[clean(p,160) for p in paths[:12]]
        result["file_count"]=len(paths)
        result["commits"]=[{"id":c["sha"][:7],"title":clean(c["commit"]["message"])} for c in commits[:12]]
        result["commit_count"]=len(commits)
    except Exception as exc:
        print("YouMod changelog comparison unavailable:",type(exc).__name__)
    return result

def history(current, previous, read_url):
    old=previous or {}
    hist=old.get("changelog",[])
    if not isinstance(hist,list): hist=[]
    hist=[e for e in hist if isinstance(e,dict) and e.get("kind") in LABELS][:9]
    if hist and all(hist[0].get(k)==current[k] for k in ("version","source_commit","original_sha256")):
        if hist[0]["kind"]!="unknown": return hist
        base={"version":hist[0].get("base_version",""),"source_commit":hist[0].get("base_commit","")}
        return [entry(current,base,read_url)]+hist[1:]
    # Initial rollout uses the earlier recorded nightly as comparison, not the current state itself.
    if not hist and (not old or (old.get("version")==current["version"] and old.get("source_commit")==current["source_commit"])):
        base=INITIAL_BASE
    else:
        base=old
    return [entry(current,base,read_url)]+hist

def header(title): return {"class":"DepictionHeaderView","title":title}
def subheader(title): return {"class":"DepictionSubheaderView","title":title}
def label(text): return {"class":"DepictionLabelView","text":text,"fontSize":15,"alignment":0}
def table(title,text): return {"class":"DepictionTableTextView","title":title,"text":text}
def section(e, detailed=False):
    title,explanation=LABELS[e["kind"]]
    views=[subheader(e["upstream_version"]+" · "+title),label(explanation)]
    if e.get("base_version"):
        views += [table("比較元",e["base_version"]),table("ソース",e["source_commit"][:7])]
    for c in e.get("commits",[]):
        views.append(label(c["id"]+"  "+c["title"]))
    if e.get("commit_count",0)>len(e.get("commits",[])):
        views.append(label("ほか "+str(e["commit_count"]-len(e["commits"]))+" コミット"))
    if detailed and e.get("files"):
        views += [subheader("変更ファイル")]+[label(p) for p in e["files"]]
        if e.get("file_count",0)>len(e["files"]): views.append(label("ほかのファイルも変更されています。"))
    return views

def depiction(current):
    entries=current["changelog"]
    first=entries[0]
    details=[header("今回の更新"),*section(first,True),table("製品版",current["product_version"]),
             table("Nightly",current["upstream_version"]),
             label("自動生成：前回配布ソースとの差分。コミット名は開発元の原文です。"),
             label("このレポは非公式ミラーです。")]
    changes=[header("最近の配布履歴")]
    for e in entries: changes.extend(section(e))
    return {"class":"DepictionTabView","minVersion":"0.4","tabs":[
        {"class":"DepictionStackView","tabname":"詳細","views":details},
        {"class":"DepictionStackView","tabname":"更新履歴","views":changes}]}

def prepare(out, manifest, previous, read_url):
    current=next((m for m in manifest if m["package"]==PACKAGE),None)
    if current is None: return None
    if current["source_repo"]!=REPO: raise ValueError("unexpected changelog repo")
    current["changelog"]=history(current,previous,read_url)
    # The URL changes on a new published build, preventing cross-version depiction caching.
    slug=re.sub(r"[^A-Za-z0-9.-]","_",current["version"])+"-"+current["source_commit"][:12]
    p=out/"depictions"/("youmod-"+slug+".json")
    p.parent.mkdir(exist_ok=True)
    p.write_text(json.dumps(depiction(current),ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    return SITE+str(p.relative_to(out))

def add_index_field(packages,url):
    if not url: return packages
    blocks=packages.decode("utf-8").strip().split("\n\n")
    found=0
    for i,b in enumerate(blocks):
        if re.search(r"(?m)^Package: "+re.escape(PACKAGE)+r"$",b):
            found+=1
            b=re.sub(r"(?im)^SileoDepiction:[^\n]*(?:\n[ \t][^\n]*)*\n?","",b)
            blocks[i]=b.rstrip()+"\nSileoDepiction: "+url
    if found!=1: raise ValueError("YouMod index record missing/ambiguous")
    return ("\n\n".join(blocks)+"\n\n").encode("utf-8")
