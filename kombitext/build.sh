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
# менюто "Километраж" (HMI плъгин): вносовете от рамката на HMI-то се свързват едва в колата; тук стигат празни заместители със
# същите имена (soname), както в CarPlay Advanced build.sh
clang "${CF[@]}" -c src/menu.cpp -o out/menu.o
printf '.data\n.globl __exidx_end, __bss_start, _end, _edata, __exidx_start\n__exidx_end: __bss_start: _end: _edata: __exidx_start: .word 0\n.text\n' > out/stubs/fw.s
for s in $(llvm-nm -u out/menu.o | awk '{print $NF}' | grep '^_ZN3bmw'); do printf '.globl %s\n.type %s,%%function\n%s: bx lr\n' $s $s $s >> out/stubs/fw.s; done
clang "${CF[@]}" -c out/stubs/fw.s -o out/stubs/fw.o
"${LD[@]}" -soname libAppFramework.A.so -o out/stubs/libAppFramework.A.so out/stubs/fw.o
"${LD[@]}" -soname libCoreFramework.A.so -o out/stubs/libCoreFramework.A.so out/stubs/empty.o
"${LD[@]}" -soname libKombiMenu.so -o out/libKombiMenu.so out/menu.o -Lout/stubs -l:libAppFramework.A.so -l:libCoreFramework.A.so -l:libc.so.3
if llvm-objdump -T out/libKombiMenu.so | grep UND | grep -q aeabi; then echo "грешка: неразрешени __aeabi_* в libKombiMenu.so"; exit 1; fi
llvm-objdump -T out/libKombiMenu.so | grep -q ' pluginAppInfo$' || { echo "грешка: няма pluginAppInfo"; exit 1; }
# "B47 Монитор" (HMI плъгин със страници на екрана): същите заместители, плюс Parcel/Message (константните методи са _ZNK)
clang "${CF[@]}" -c src/b47mon.cpp -o out/b47mon.o
printf '.data\n.globl __exidx_end, __bss_start, _end, _edata, __exidx_start\n__exidx_end: __bss_start: _end: _edata: __exidx_start: .word 0\n.text\n' > out/stubs/fw2.s
for s in $( (llvm-nm -u out/menu.o; llvm-nm -u out/b47mon.o) | awk '{print $NF}' | grep -E '^_ZN(K)?3bmw' | sort -u); do printf '.globl %s\n.type %s,%%function\n%s: bx lr\n' $s $s $s >> out/stubs/fw2.s; done
clang "${CF[@]}" -c out/stubs/fw2.s -o out/stubs/fw2.o
"${LD[@]}" -soname libAppFramework.A.so -o out/stubs/libAppFramework.A.so out/stubs/fw2.o
"${LD[@]}" -soname libB47Mon.so -o out/libB47Mon.so out/b47mon.o -Lout/stubs -l:libAppFramework.A.so -l:libCoreFramework.A.so -l:libc.so.3
if llvm-objdump -T out/libB47Mon.so | grep UND | grep -q aeabi; then echo "грешка: неразрешени __aeabi_* в libB47Mon.so"; exit 1; fi
llvm-objdump -T out/libB47Mon.so | grep -q ' pluginAppInfo$' || { echo "грешка: няма pluginAppInfo в libB47Mon.so"; exit 1; }
python3 plugin/make_b47mon.py out
python3 plugin/make_menu.py out
cp plugin/KombiMenu.manifest out/

python3 tests/test_host.py "$UP"
python3 tests/test_scripts.py
python3 tests/test_menu.py
python3 tests/test_b47mon.py
cp kombitext.sh boot.sh install.bat out/
# текстовите файлове в един скрипт (едно качване, една парола по-малко): sh kombitext-files.sh <папка>
{
    echo '#!/bin/sh'
    echo '# kombitext: текстовите файлове; пуска се като: sh kombitext-files.sh <папка>'
    echo 'cd "$1" || exit 1'
    for f in kombitext.sh boot.sh KombiMenu.manifest KombiMenu.xml KombiMenu-vehicle.xml B47Mon.manifest B47Mon.xml; do
        grep -q '^KT_FILE_END$' out/$f && { echo "грешка: $f съдържа KT_FILE_END"; exit 1; }
        echo "cat > $f <<'KT_FILE_END'"
        cat out/$f
        echo 'KT_FILE_END'
    done
    echo 'chmod 755 kombitext.sh boot.sh'
    echo 'echo "текстовите файлове: готово"'
} > out/kombitext-files.sh
# Windows (и zip-ът там) не различава главни от малки букви: две имена, които се различават само така, се презаписват
dup=$(ls out | tr 'A-Z' 'a-z' | sort | uniq -d); [ -z "$dup" ] || { echo "грешка: имена, еднакви без главни букви: $dup"; exit 1; }
( cd out && sha256sum libkombitext.so libKombiMenu.so libB47Mon.so KombiMenu_ALL_Texts.zip B47Mon_ALL_Images.zip kombitext-files.sh > SHA256SUMS )
echo "Готово: out/libkombitext.so"
