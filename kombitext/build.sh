#!/bin/bash
# Компилира libkombitext.so (ARMv7, QNX, freestanding) в out/ и пуска тестовете срещу симулиран километраж.
# Нужни: clang, ld.lld, c++, python3, git. Кодът за връзката с километража (kombi.h) се взима от st1ng/nbtevo-carplay-advanced.
set -euo pipefail
cd "$(dirname "$0")"
UP_TAG=v1.5.3
UP=${KT_UPSTREAM:-upstream}
[ -d "$UP/src" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$UP_TAG" https://github.com/st1ng/nbtevo-carplay-advanced.git "$UP"
CF=(-target armv7-none-eabi -march=armv7-a -mfloat-abi=soft -ffreestanding -fPIC -Os -mno-unaligned-access -fno-exceptions -fno-rtti -nostdlib -Wno-everything)
LD=(ld.lld -shared -z max-page-size=4096 -z common-page-size=4096 -z norelro -z noseparate-code --no-rosegment --hash-style=sysv --no-eh-frame-hdr -z nognustack --allow-shlib-undefined)
mkdir -p out/stubs
clang "${CF[@]}" -I"$UP/src" -c src/kombitext.cpp -o out/kombitext.o
echo > out/stubs/empty.c
clang "${CF[@]}" -x c -c out/stubs/empty.c -o out/stubs/empty.o
"${LD[@]}" -soname libc.so.3 -o out/stubs/libc.so.3 out/stubs/empty.o
"${LD[@]}" -soname libkombitext.so -o out/libkombitext.so out/kombitext.o -Lout/stubs -l:libc.so.3
# QNX's libc няма __aeabi_* помощниците: нищо такова не трябва да остава неразрешено
if llvm-objdump -T out/libkombitext.so | grep UND | grep -q aeabi; then echo "грешка: неразрешени __aeabi_* символи"; exit 1; fi
echo "Внесени символи (трябва да са от libc.so.3):"
llvm-objdump -T out/libkombitext.so | awk '/UND/ {print "  " $NF}'
python3 tests/test_host.py "$UP"
python3 tests/test_scripts.py
cp kombitext.sh boot.sh install.bat out/
( cd out && sha256sum libkombitext.so kombitext.sh boot.sh > SHA256SUMS )
echo "Готово: out/libkombitext.so"
