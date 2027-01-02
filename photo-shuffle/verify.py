import hashlib,json,os,plistlib,shutil,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parent
dest=root.parent/"shuffle-debs"
dest.mkdir(exist_ok=True)
files=list((root/"packages").glob("*.deb")); assert len(files)==1, files
deb=files[0]
def field(k):return subprocess.check_output(["dpkg-deb","-f",str(deb),k],text=True).strip()
name="PhotoShuffleFix";pkg="com.rufwao.photoshufflefix"; version="0.1.0~beta2"
assert (field("Name"),field("Package"),field("Version"),field("Architecture"))==(name,pkg,version,"iphoneos-arm64")
assert "preferenceloader" in field("Depends")
with tempfile.TemporaryDirectory() as td:
    subprocess.run(["dpkg-deb","-x",str(deb),td],check=True)
    ext=Path(td)/"var/jb/Library/MobileSubstrate/DynamicLibraries"
    dylib=ext/(name+".dylib"); filt=ext/(name+".plist")
    assert dylib.exists() and filt.exists()
    subprocess.run(["lipo",str(dylib),"-verify_arch","arm64","arm64e"],check=True)
    converted=Path(td)/"filter.xml"
    subprocess.run(["plutil","-convert","xml1","-o",str(converted),str(filt)],check=True)
    assert plistlib.loads(converted.read_bytes())["Filter"]=={"Executables":["PhotosPosterProvider"]}
    prefs=Path(td)/"var/jb/Library/PreferenceLoader/Preferences/PhotoShuffleFix.plist"
    spec=plistlib.loads(prefs.read_bytes())
    assert spec["entry"]=={"cell":"PSLinkCell","label":name,"bundle":"PhotoShuffleFixPrefs","detail":"PSFRootListController","isController":True}
    bundle=Path(td)/"var/jb/Library/PreferenceBundles/PhotoShuffleFixPrefs.bundle"
    info=plistlib.loads((bundle/"Info.plist").read_bytes())
    binary=bundle/info["CFBundleExecutable"]
    assert info["NSPrincipalClass"]=="PSFRootListController" and binary.is_file()
    subprocess.run(["lipo",str(binary),"-verify_arch","arm64","arm64e"],check=True)
    root_spec=plistlib.loads((bundle/"Root.plist").read_bytes())
    values={x["key"]:x["default"] for x in root_spec["items"] if "key" in x}
    assert any(x.get("cell")=="PSButtonCell" and x.get("action")=="showDiagnostics" for x in root_spec["items"])
    symbols=subprocess.check_output(["nm","-m",str(binary)],text=True)
    assert "PSFRootListController" in symbols and "PSFDiagnosticViewController" in symbols
    assert values=={"Randomize":False,"Diagnostics":True}
    print(subprocess.check_output(["otool","-L",str(dylib)],text=True))
target=dest/(pkg+"_"+version+"_iphoneos-arm64.deb")
shutil.copyfile(deb,target)
manifest=[{"name":name,"package":pkg,"version":version,"file":target.name,"sha256":hashlib.sha256(target.read_bytes()).hexdigest(),"source_commit":os.environ["GITHUB_SHA"]}]
(dest/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(json.dumps(manifest,indent=2))
