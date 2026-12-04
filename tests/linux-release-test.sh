#!/bin/sh
# platform: host-agnostic
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; export ROOT
python3 - <<'PY'
import os,pathlib,re
text=(pathlib.Path(os.environ['ROOT'])/'.github/workflows/release.yml').read_text()
jobs={};current=None
for line in text.splitlines():
 m=re.fullmatch(r'  ([a-zA-Z0-9_-]+):',line)
 if m:current=m[1];jobs[current]=[]
 elif current:jobs[current].append(line)
def closure(name):
 block='\n'.join(jobs[name]);m=re.search(r'^    needs: \[([^]]+)\]',block,re.M)
 direct=[] if not m else [n.strip() for n in m[1].split(',')]
 return set(direct).union(*(closure(n) for n in direct))
assert {'build-linux','on-linux-mavericks','verify-linux'} <= closure('publish'),'publish can bypass Linux correctness gates'
assert 'build-linux' in closure('collect'),'collection can omit the Linux product'
for name in ('build-cross', 'build-native'):
 assert '    runs-on: ubuntu-latest' in jobs[name],f'{name} still uses a Darwin build runner'
assert {'on-mavericks','on-apple-silicon'} <= closure('publish'),'publish can bypass Darwin execution'
assert 'on-apple-silicon' in closure('collect'),'the required collect check can bypass the new target job'
assert 'on-mavericks' in closure('on-apple-silicon'),'the Apple Silicon runner can start before the guest passes'
apple='\n'.join(jobs['on-apple-silicon'])
assert 0 <= apple.find('"$BUILD_VERSION" > VERSION') < apple.index('run-repo-tests.sh'),'Apple Silicon packaging fixtures need VERSION before the repo tests'
assert set(n for n in jobs if '    runs-on: macos-26' in jobs[n]) == {'on-apple-silicon'},'release requires another Apple Silicon runner'
assert 'variant-cross' in apple and 'build/test-installed-apple-silicon.sh' in apple,'Apple Silicon job must exercise the candidate installer'
guest='\n'.join(jobs['on-mavericks'])
assert 'REQUIRE_DARWIN_EXECUTION=1' in guest and 'tests/smoke-native.sh' in guest,'Mavericks guest must execute the installed compiler and its output'
collect='\n'.join(jobs['collect'])
assert 'dist/clang22-*-linux-x86_64.tar.gz' in collect,'Linux archive excluded from release handoff'
assert 'dist/clang22-*-linux-x86_64.manifest.json' in collect,'Linux manifest excluded from release handoff'
print('PASS: publication and collection depend on Linux target verification and assets')
PY
