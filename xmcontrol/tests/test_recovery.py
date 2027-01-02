"""Structural guard tests for beta5: never rely on a physical device for these."""
from pathlib import Path
import plistlib
r=Path(__file__).resolve().parents[1]
s=(r/"native/XMProbe.m").read_text()
boot=s.split("__attribute__((constructor))",1)[1]
for term in ("dlopen(","method_setImplementation(","XMGet(","EAAccessoryManager","EASession","XMCreateSonitusPrefs(","XMInstalledSonitusVersion(","BluetoothManager","AVOutputContext"):
    assert term not in boot,term
for term in ("method_setImplementation(","[[EASession alloc]","allSharedAudioOutputContexts","XMCreateSonitusPrefs","initWithIdentifier:","registerDefaults:","SonyController","valueForKey:"):
    assert term not in s,term
assert 'Bundles = ( "com.apple.springboard" )' in (r/"XMControl.plist").read_text()
assert 'WidgetExtension' not in (r/"XMControl.plist").read_text()
assert 'if(!XMCheckpoint(phase))return NO;' in s
assert 'XMCheckpointExists()' in s
assert 'xm_diag_precheck(' in s and 'xm_diag_runtime_gate(' in s
assert 'mode-native-setter-await-backend-timer' in s
assert 'XM_MODE_TEST_REQUEST' not in boot
assert 'explicit-wireless-iap-request' in s and '0x80' in s
assert 'XMServiceWakeDone=YES' in s
assert 'void)refreshConnection{ /* CC opening must never launch a hardware probe.' in s
assert 'XMReadSnapshot():nil' in s
assert 'XMWriteSnapshot([self.snapshot copy])&&XMCheckpoint(phase)' in s
assert 'XMRouteOwnerCount(d,all)==1' in s
assert 'CFPreferencesCopyValue' in s and 'availableBluetoothListeningModes' in s
assert 'setCurrentBluetoothListeningMode:error:' in s
assert 'Recovery checkpoint:' in (r/"native/XMShared.m").read_text()
p=plistlib.loads((r/"prefs/Resources/Root.plist").read_bytes())
assert not any(q.get("action")=="testTransparency" for q in p["items"])
assert any(q.get("action")=="showDiagnostics" for q in p["items"])
print("recovery structural guards passed")

# Opening streams must always drain before the first GET, including input-before-output ordering.
app=(r/'linkapp/main.m').read_text()
assert 'self.inputOpen&&self.outputOpen)[self beginDrain]' in app
assert 'BOOL preQuery=!self.started||self.draining||self.awaitingQueryWrite;' in app
assert 'self.queryBytesRemaining=self.outbox.length+n' in app
assert 'if(!self.queryBytesRemaining){self.awaitingQueryWrite=NO;[self armResponseTimer:self.ticket];}' in app
