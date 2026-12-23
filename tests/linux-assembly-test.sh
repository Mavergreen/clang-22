#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; export ROOT
python3 - <<'PY'
import os, pathlib, tempfile, subprocess, json, plistlib, tarfile, hashlib
root=pathlib.Path(os.environ['ROOT'])
with tempfile.TemporaryDirectory(prefix='linux assembly ') as t:
    t=pathlib.Path(t); host=t/'host'; export=t/'export'; out=t/'relocated compiler'
    host.mkdir(); (host/'bin').mkdir()
    def call(script,*args,good=True):
        r=subprocess.run(['sh',str(root/'build'/script),*map(str,args)],text=True,capture_output=True)
        assert (r.returncode==0)==good,(r.returncode,r.stdout,r.stderr)
    call('target-manifest.sh','record',host)
    for name in ['clang','clang++','ld64.lld']:
        p=host/'bin'/name;p.write_text('#!/bin/sh\nexit 0\n');p.chmod(0o755)
    stage=t/'target'; stage.mkdir()
    for name in ['bin/clang.cfg','bin/clang++.cfg','bin/portable-ld','include/c++/v1/vector','include/recaulk/time.h','lib/librecaulk.a','lib/librecaulk-libsystem.a','lib/librecaulk-rest.a','share/recaulk/libsystem-overrides.txt','lib/x86_64-apple-darwin/libc++.a','lib/x86_64-apple-darwin/cxxabi-autolink.o','lib/clang/22/include/stddef.h','lib/clang/22/lib/darwin/libclang_rt.osx.a','lib/clang/22/lib/darwin/libclang_rt.profile_osx.a']:
        p=stage/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text('--target=x86_64-apple-macos10.9\n' if name.endswith('.cfg') else 'target')
    call('target-manifest.sh','record',stage)
    call('export-target.sh',stage,export)
    call('assemble-linux.sh',host,export,out)
    assert (out/'lib/librecaulk.a').read_text()=='target'
    assert '--ld-path=<CFGDIR>/ld64.lld' in (out/'bin/clang.cfg').read_text()
    assert not (out/'SDKs').exists()
    ident=host/'.target-identity';d=json.loads(ident.read_text());d['revision']='wrong';ident.write_text(json.dumps(d))
    call('assemble-linux.sh',host,export,t/'bad',good=False)
    real_sdk=t/'real-sdk';real_sdk.mkdir()
    sdk=t/'sdk';sdk.symlink_to(real_sdk,target_is_directory=True)
    run=lambda good: subprocess.run([str(out/'bin/setup-sdk'),str(sdk)],capture_output=True).returncode==0
    assert not run(False)
    (sdk/'SDKSettings.plist').write_bytes(plistlib.dumps({'Version':'11.3'}))
    (sdk/'usr/lib').mkdir(parents=True);(sdk/'usr/lib/libSystem.dylib').write_text('stub')
    assert not run(False)
    (sdk/'SDKSettings.plist').write_bytes(plistlib.dumps({'Version':'10.9'}))
    assert not run(False), 'unverified SDK directory accepted'
    header=sdk/'usr/include/test.h';header.parent.mkdir();header.write_text('pinned header')
    archive=t/'MacOSX10.9.sdk.tar.xz'
    with tarfile.open(archive,'w:xz') as a:a.add(real_sdk,arcname='MacOSX10.9.sdk')
    identity_file=out/'share/clang22/identity.json'
    identity=json.loads(identity_file.read_text())
    identity['sdk']='https://example.invalid/sdk '+hashlib.sha256(archive.read_bytes()).hexdigest()+' MacOSX10.9.sdk.tar.xz MacOSX10.9.sdk'
    identity_file.write_text(json.dumps(identity))
    assert run(True)
    assert (out/'SDKs/MacOSX10.9.sdk').resolve()==sdk.resolve()
    # Shipyard adds this exact metadata to SDKs that originally ship only a plist.
    settings={'CanonicalName':'macosx10.9','MaximumDeploymentTarget':'10.9','Version':'10.9'}
    identity['sdk_settings']=settings
    identity_file.write_text(json.dumps(identity))
    metadata=sdk/'SDKSettings.json';metadata.write_text(json.dumps(settings)+'\n')
    assert run(True), 'shipyard SDK metadata rejected'
    identity['sdk_settings']=None;identity_file.write_text(json.dumps(identity))
    assert not run(False), 'undeclared SDK metadata accepted'
    identity['sdk_settings']=settings;identity_file.write_text(json.dumps(identity))
    metadata.write_text(json.dumps(dict(settings,Version='11.0')))
    assert not run(False), 'changed SDK metadata accepted'
    metadata.unlink();metadata.symlink_to(sdk/'SDKSettings.plist')
    assert not run(False), 'symlink substituted for SDK metadata accepted'
    metadata.unlink();metadata.write_text(json.dumps(settings))
    extra=sdk/'unapproved.h';extra.write_text('not in the archive')
    assert not run(False), 'arbitrary extra SDK file accepted'
    extra.unlink()
    header.write_text('corrupted header')
    assert not run(False), 'reused SDK header corruption accepted'
    header.write_text('pinned header')
    assert run(True)
    # SDKs linked to an SDK product, as fetch_clang22.sh wires ../sdk10-9/SDKs: a second setup is a no-op.
    import shutil
    shutil.rmtree(out/'SDKs')
    product=t/'sdk10-9/SDKs';(product/'MacOSX10.9.sdk/usr/lib').mkdir(parents=True)
    (product/'MacOSX10.9.sdk/SDKSettings.plist').write_bytes(plistlib.dumps({'Version':'10.9'}))
    (product/'MacOSX10.9.sdk/usr/lib/libSystem.dylib').write_text('stub')
    (out/'SDKs').symlink_to(product,target_is_directory=True)
    assert run(True), 'an SDKs already linked to the sdk10-9 product refused'
    assert (out/'SDKs').is_symlink() and os.readlink(out/'SDKs')==str(product), 'the product link was replaced'
    assert not (product/'MacOSX10.9.sdk').is_symlink(), 'the product SDK was replaced'
    (product/'MacOSX10.9.sdk/SDKSettings.plist').write_bytes(plistlib.dumps({'Version':'11.3'}))
    assert not run(False), 'an SDKs linked to a product without a 10.9 SDK accepted'
    # A real SDK directory in a real SDKs is still never replaced.
    (out/'SDKs').unlink();(out/'SDKs/MacOSX10.9.sdk').mkdir(parents=True)
    assert not run(False), 'a real SDK directory replaced'
    assert not (out/'SDKs/MacOSX10.9.sdk').is_symlink()

print('PASS: assembly identity, target contents, linker and SDK setup')
PY
