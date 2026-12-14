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
assert {'build-linux','on-mavericks-linux-built','verify-linux'} <= closure('publish'),'publish can bypass Linux correctness gates'
assert 'build-linux' in closure('collect'),'collection can omit the Linux product'
for name in ('build-cross', 'build-native'):
 assert '    runs-on: ubuntu-latest' in jobs[name],f'{name} still uses a Darwin build runner'
assert {'on-mavericks','on-apple-silicon'} <= closure('publish'),'publish can bypass Darwin execution'
assert 'on-apple-silicon' in closure('collect'),'the required collect check can bypass the new target job'
assert 'on-mavericks' in closure('on-apple-silicon'),'the Apple Silicon runner can start before the guest passes'
apple='\n'.join(jobs['on-apple-silicon'])
assert set(n for n in jobs if '    runs-on: macos-26' in jobs[n]) == {'on-apple-silicon'},'release requires another Apple Silicon runner'
assert 'name: cross-pkg' in apple and 'build/test-installed-apple-silicon.sh' in apple,'Apple Silicon job must exercise the candidate installer'
assert 'run-repo-tests.sh' not in apple and 'tests/recaulk-headers-test.sh' in apple,'the Apple Silicon job runs only recaulk-headers of the repo tests'
cross='\n'.join(jobs['build-cross'])
assert 'name: cross-pkg' in cross and 'path: dist/mavericks-clang-22-cross-*.pkg' in cross,'build-cross must upload the cross pkg alone'
assert 'test -f "dist/mavericks-clang-22-cross-$BUILD_VERSION.pkg"' in cross,'the cross pkg must be the name test-installed installs'
tests='\n'.join(jobs['tests'])
assert '    runs-on: ubuntu-latest' in tests and 'if:' not in tests,'the repo tests run on Linux on every push'
assert 0 <= tests.find('"$BUILD_VERSION" > VERSION') < tests.index('run-repo-tests.sh'),'packaging fixtures need VERSION before the repo tests'
assert {'tests'} <= closure('publish') and 'tests' in closure('collect'),'publish and the required collect check can bypass the repo tests'
assert "needs.tests.result == 'success'" in '\n'.join(jobs['collect']),'collect must fail when the repo tests do'
guest='\n'.join(jobs['on-mavericks'])
assert 'REQUIRE_DARWIN_EXECUTION=1' in guest and 'tests/smoke-native.sh' in guest,'Mavericks guest must execute the installed compiler and its output'
assert 'for t in export-list fetch-recaulk package-manifest verify-relocatable-gate; do' in guest and 'must env PATH="$T:$PATH" SOURCE_DATE_EPOCH="$(cat .source-date-epoch)"' in guest and 'CC=$I/clang22/bin/clang CXX=$I/clang22/bin/clang++ sh "tests/$t-test.sh"' in guest,'the macOS-only repo tests must pass in the guest with this run\'s clang22'
assert 'ar:llvm-ar' in guest and 'nm:llvm-nm' in guest and 'lipo:llvm-lipo' in guest and 'otool:llvm-otool' in guest,'the guest has no Command Line Tools: the moved tests take clang22\'s ar, nm, lipo and otool by name'
assert re.search(r'(?m)^\s*envs: .*\bSHIPYARD_VERSION\b', '\n'.join(map(str, jobs['on-mavericks']))),'the guest\'s copied scripts have no git to read shipyard\'s version from: package-manifest needs SHIPYARD_VERSION'
assert 'git log -1 --format=%ct > .source-date-epoch' in '\n'.join(jobs['on-mavericks']),'the guest has no git: the runner records the commit time for package-manifest'
collect='\n'.join(jobs['collect'])
assert 'dist/clang22-*-linux-x86_64.tar.gz' in collect,'Linux archive excluded from release handoff'
assert 'dist/clang22-*-linux-x86_64.manifest.json' in collect,'Linux manifest excluded from release handoff'
print('PASS: publication and collection depend on Linux target verification and assets')
PY
