# Clang 22 for Mavericks

Clang targets x86_64 Mac OS X 10.9 by default. The release includes clang, lld
and the target runtimes. The installed compiler uses the tools and libraries
from llvm22 and libcxx22. Each release's `siblings` file lists the three
versions in the order clang22, llvm22, libcxx22.

## Mac installation and upgrades

Install [Longboat](https://github.com/Mavergreen/longboat) and run
`sudo longboat sdk install 10.9`. Download the Clang release's `siblings`,
libcxx22 and compiler packages, and the matching universal package from
[llvm-22](https://github.com/Mavergreen/llvm-22/releases). Verify the packages
against their releases' SHA256SUMS before installing.

For the first upgrade from the self-contained compiler, install the runtime
and LLVM before accepting the Clang update. Keep newer dependencies if they
are already installed. The installer checks the prerequisites before replacing
the old compiler.

```sh
read -r clang llvm runtime < siblings
sudo installer -pkg "libcxx22-$runtime.pkg" -target /
sudo installer -pkg "llvm22-$llvm.pkg" -target /
```

On Mavericks run `sudo installer -pkg "mavericks-clang-22-native-$clang.pkg" -target /`.
On Apple Silicon run `sudo installer -pkg "mavericks-clang-22-cross-$clang.pkg" -target /`.
Open a new terminal and run `clang++-22 -o hello hello.cpp`. Run `./hello` on Mavericks.

Keep a verified copy of the previous compiler package until the upgrade
finishes. If installation is interrupted and the compiler is missing, reinstall
the previous package, check `clang++-22 --version`, then retry the upgrade
with the required dependencies installed. Recovery is manual.

The standalone Mac archive bundles both dependencies. Keep the extracted
directories together and run `bin/setup-sdk /path/to/MacOSX10.9.sdk` from
the archive root before invoking `bin/clang++`.

## Linux x86_64

Use the current [Shipyard](https://github.com/Mavergreen/shipyard)
installation scripts with the release's verified `siblings` file. This
resolves the SDK and both sibling products before installing the compiler.

```sh
read -r clang llvm runtime < siblings
sh "$SHIPYARD_SCRIPTS/install-products.sh" --pin "llvm22@$llvm" --pin "libcxx22@$runtime" "clang22@$clang"
/usr/local/mavergreen/clang22/bin/clang++ -o hello hello.cpp
```

Copy the resulting executable to Mavericks to run it.
