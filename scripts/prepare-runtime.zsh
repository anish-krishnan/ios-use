#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build
cd .build
file=llama-b13718-xcframework.zip
if [[ ! -e "$file" ]]; then
    curl -fL --retry 3 -o "$file.part" "https://github.com/ggml-org/llama.cpp/releases/download/b13718/$file"
    mv "$file.part" "$file"
fi
echo "244fd9eabbefa28779baca29a4e1392726c31887c15f7e0ff0fb2f5347e8a8a0  $file" | shasum -a 256 -c -
unzip -qo "$file"
