import hashlib,json,os,plistlib,shutil,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[1]
dest=root.parent/"poc-debs"
dest.mkdir(exist_ok=True)
manifest=[]
previous={e["name"]:e for e in json.loads((dest/"manifest.json").read_text())}
for name in ("DockFit","CCExit"):
    files=list((root/name/"packages").glob("*.deb"))
    assert len(files)==1,(name,files)
    deb=files[0]
    def field(k): return subprocess.check_output(["dpkg-deb","-f",str(deb),k],text=True).strip()
    pkg="com.rufwao."+name.lower()
    assert field("Package")==pkg and field("Architecture")=="iphoneos-arm64" and field("Name")==name
    ver=field("Version")
    assert ver=={"DockFit":"0.1.0","CCExit":"0.1.4"}[name],ver
    if name=="DockFit":
        entry=previous[name]
        assert entry["version"]==ver
        deb=dest/entry["file"]
        assert hashlib.sha256(deb.read_bytes()).hexdigest()==entry["sha256"]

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
        if name=="CCExit":
            pref=Path(td)/"var/jb/Library/PreferenceLoader/Preferences/CCExit.plist"
            spec=plistlib.loads(pref.read_bytes())
            assert spec["entry"]=={"cell":"PSLinkCell","label":"CCExit","bundle":"CCExitPrefs","detail":"CCExitRootListController","isController":True}
            bundle=Path(td)/"var/jb/Library/PreferenceBundles/CCExitPrefs.bundle"
            info=plistlib.loads((bundle/"Info.plist").read_bytes())
            binary=bundle/info["CFBundleExecutable"]
            assert info["NSPrincipalClass"]=="CCExitRootListController" and binary.is_file()
            subprocess.run(["lipo",str(binary),"-verify_arch","arm64","arm64e"],check=True)
            spec=plistlib.loads((bundle/"Root.plist").read_bytes())
            assert any(x.get("cell")=="PSButtonCell" and x.get("action")=="showDiagnostics" for x in spec["items"])
            values={x["key"]:x["default"] for x in spec["items"] if "key" in x}
            assert values=={"Enabled":True,"TapEnabled":True,"SwipeEnabled":True,"FadeMilliseconds":160.,"NoAnimation":False,"Diagnostics":True}
            symbols=subprocess.check_output(["nm","-m",str(binary)],text=True)
            assert "CCExitRootListController" in symbols and "CCExitDiagnosticViewController" in symbols
            slider=next(x for x in spec["items"] if x.get("cell")=="PSSliderCell")
            assert (slider["key"],slider["default"],slider["min"],slider["max"])==("FadeMilliseconds",160.,50.,500.)
            assert "preferenceloader" in field("Depends")
        print(subprocess.check_output(["otool","-L",str(dylib)],text=True))
    if name=="DockFit":
        manifest.append(previous[name]); continue
    target=dest/(pkg+"_"+ver+"_iphoneos-arm64.deb")
    shutil.copyfile(deb,target)
    manifest.append({"name":name,"package":pkg,"version":ver,"file":target.name,"sha256":hashlib.sha256(target.read_bytes()).hexdigest(),"source_commit":os.environ["GITHUB_SHA"]})
(dest/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
print(json.dumps(manifest,indent=2))
