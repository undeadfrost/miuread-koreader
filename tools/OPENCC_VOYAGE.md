# OpenCC runtime for Kindle Voyage

The Voyage build uses the OpenCC 1.4.2 CLI with the upstream standard s2t and
t2s dictionaries. The source distribution includes the upstream source archive
under third_party. It comes from the OpenCC 1.4.2 release on PyPI.

The SHA-256 of opencc-1.4.2.tar.gz is
47977905f131d7d9cfcec29fba5d841154907e1da73103105a4a68744e0f4f1a.
The runtime manifest lists the checksums of the binary, configurations and
dictionaries.

To rebuild the binary, extract the upstream archive. Put Zig 0.17.0, CMake,
and Ninja on PATH. Run the following from the MiuRead source root.

~~~sh
cmake -G Ninja -S opencc-1.4.2 -B opencc-voyage \
  -DCMAKE_TOOLCHAIN_FILE="$PWD/tools/opencc-voyage-arm.cmake" \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DENABLE_GTEST=OFF -DENABLE_BENCHMARK=OFF \
  -DBUILD_PYTHON=OFF -DOPENCC_ENABLE_INSTALL=OFF \
  -DBUILD_OPENCC_JIEBA_PLUGIN=OFF
cmake --build opencc-voyage --target opencc
~~~

Use opencc-voyage/src/tools/opencc as the Kindle Voyage executable. Dictionary
generation uses the upstream OpenCC build on the host, or the dictionary files
from the matching upstream OpenCC 1.4.2 release. Copy only the files listed in
miuread.koplugin/libs/kindlepw2/opencc/sha256.txt into the runtime directory.
