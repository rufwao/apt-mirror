import unittest,json,tempfile
from pathlib import Path
import youmod_changelog as c

A="a"*40; B="b"*40
def meta(v,sha):
    return {"package":c.PACKAGE,"source_repo":c.REPO,"version":v,"upstream_version":v,"product_version":"2.1","source_commit":sha,"original_sha256":"c"*64}
def cmp(files):
    return lambda url,api:json.dumps({"status":"ahead","total_commits":1,"files":[{"filename":p} for p in files],"commits":[{"sha":B,"commit":{"message":"fix: test <script>"}}]})
class Check(unittest.TestCase):
    def test_same(self):
        old,new=meta("1",A),meta("2",A)
        self.assertEqual(c.history(new,old,cmp([]))[0]["kind"],"same")
    def test_types(self):
        for files,kind in [(["README.md"],"docs"),(["control",".github/workflows/build.yml","tools/run.sh"],"maintenance"),(["Sources/Foo.x","README.md"],"code")]:
            self.assertEqual(c.entry(meta("2",B),meta("1",A),cmp(files))["kind"],kind)
    def test_repeat(self):
        old,new=meta("1",A),meta("2",B)
        new["changelog"]=c.history(new,old,cmp(["Sources/Foo.x"]))
        self.assertEqual(c.history(new,new,None),new["changelog"])
    def test_failure(self):
        def fail(*a,**kw): raise OSError()
        old,new=meta("1",A),meta("2",B)
        new["changelog"]=c.history(new,old,fail)
        self.assertEqual(new["changelog"][0]["kind"],"unknown")
        self.assertEqual(c.history(new,new,cmp(["README.md"]))[0]["kind"],"docs")
    def test_index(self):
        with tempfile.TemporaryDirectory() as td:
            new=meta("2",B); url=c.prepare(Path(td),[new],meta("1",A),cmp(["control"]))
            p=next(Path(td).glob("depictions/*.json")); data=json.loads(p.read_text())
            self.assertEqual(data["class"],"DepictionTabView")
            self.assertEqual(len(data["tabs"]),2)
            packages=b"Package: dev.water888.youmod\nVersion: 2\nSileoDepiction: old\n\nPackage: other\nVersion: 1\n\n"
            updated=c.add_index_field(packages,url).decode()
            self.assertIn("SileoDepiction: "+url,updated)
            self.assertNotIn("SileoDepiction: old",updated)
            self.assertIn("Package: other\nVersion: 1",updated)
if __name__=="__main__": unittest.main()
