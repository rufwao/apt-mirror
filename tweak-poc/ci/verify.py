import hashlib,json,os,plistlib,shutil,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[1]
dest=root.parent/"poc-debs"
dest.mkdir(exist_ok=True)
manifest=[]
for name in ("DockFit","CCExit"):
    files=list((root/name/"packages").glob("*.deb"))
    assert len(files)==1,(name,files)
    deb=files[0]
    def field(k): return subprocess.check_output(["dpkg-deb","-f",str(deb),k],text=True).strip()
    pkg="com.rufwao."+name.lower()
    assert field("Package")==pkg and field("Architecture")=="iphoneos-arm64"
    ver=field("Version")
    assert ver=="0.1.0~poc2",ver
    with tempfile.TemporaryDirectory() as td:
        subprocess.run(["dpkg-deb","-x",str(deb),td],check=True)
        ext=Path(td)/"var/jb/Library/MobileSubstrate/DynamicLibraries"
        dylib=ext/(name+".dylib")
        filt=ext/(name+".plist")
        assert dylib.is_file() and filt.is_file(),list(Path(td).rglob("*"))
        subprocess.run(["lipo",str(dylib),"-verify_arch","arm64","arm64e"],check=True)
        # plutil handles the OpenStep filter format produced by Theos.
        converted=Path(td)/"filter.xml"
        subprocess.run(["plutil","-convert","xml1","-o",str(converted),str(filt)],check=True)
        assert plistlib.loads(converted.read_bytes())["Filter"]["Bundles"]==["com.apple.springboard"]
        print(subprocess.check_output(["otool","-L",str(dylib)],text=True))
    target=dest/(pkg+"_"+ver+"_iphoneos-arm64.deb")
    shutil.copyfile(deb,target)
    manifest.append({"name":name+" (Experimental PoC)","package":pkg,"version":ver,"file":target.name,"sha256":hashlib.sha256(target.read_bytes()).hexdigest(),"source_commit":os.environ["GITHUB_SHA"]})
(dest/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(json.dumps(manifest,indent=2))
