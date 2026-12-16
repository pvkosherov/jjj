#!/bin/sh
# kombitext: текстовите файлове; пуска се като: sh kombitext-files.sh <папка>
cd "$1" || exit 1
cat > kombitext.sh <<'KT_FILE_END'
#!/bin/sh
# kombitext.sh — свой текст в километража на BMW G-серия с NBT Evo (iDrive 6). Пуска се на мултимедията през SSH.
#
#   sh kombitext.sh install            (от папката, в която са качени файловете) копира в /var/opt/hmi/data/rw/kombitext
#   sh /var/opt/hmi/data/rw/kombitext/kombitext.sh <команда>
#     probe                            отговаря ли километражът (нищо не се праща)
#     show "ТЕКСТ" [секунди] [число]   показва текста (по подразбиране 20 s) и после го маха
#     start ["ТЕКСТ"] [число]          показва на заден план, докато не дадеш stop; текстът се сменя с set
#     set "ТЕКСТ" [число]              сменя текста, докато работи start
#     stop                             спира start и маха текста
#     demo                             няколко съобщения едно след друго (~25 s)
#     engine [oil,coolant]             данни от двигателя на живо (по ред), докато не дадеш stop
#                                      показатели: oil, coolant, intake, volt, boost
#     obd 05                           една OBD заявка 01 05 към двигателя: суров отговор (за проверка)
#     most [0105 22F405 ...]           връзката с двигателя през MOST (без ENET): стъпките и суровите отговори
#     clear                            маха каквото е останало в километража
#     log                              последните съобщения на start
#     autostart on [coolant,intake,volt]  engine сам при всяко пускане на мултимедията (ред в /bin/start_screen.sh)
#     autostart off                    маха реда от /bin/start_screen.sh
#     autostart                        включен ли е; лог на автоматичния старт
#     restart [показатели]             engine отначало (менюто го ползва, когато смениш показател)
#     menu on | menu nav | menu off   менюто "Километраж" в iDrive: в Моят автомобил / в Навигация / махане
#                                      (важи след рестарт на мултимедията)
#     arrows                           проба: 4 варианта без стрелки, по 12 s ("Вариант 1".."Вариант 4")
#     arrows 1..4 | arrows off         избира варианта за engine/show (off = стрелките както досега)
#     number                           проба: 4 варианта без числото под текста ("34 m"), по 12 s
#     number 1..4 | number off         избира варианта (off = числото както досега)
#     uninstall                        спира и изтрива всичко (и автоматичния старт, и менюто)
D=${KT_TEST_D:-/var/opt/hmi/data/rw/kombitext}            # KT_TEST_*: само за тестовете
DD=${KT_TEST_DD:-/fs/sda1/opt/hmi/data/ID5/kombitext}     # същата папка на диска (/var го няма при зареждане)
LIB=$D/libkombitext.so
SHM=${KT_TEST_SHM:-/dev/shmem}
FILE=$SHM/kombitext.txt
RUN=$SHM/kombitext.engine
LOG=$SHM/kombitext.log
PAUSE=$SHM/kombitext.paused
PIDF=$SHM/kombitext.pid
BLOG=$SHM/kombitext.boot.log
SS=${KT_TEST_SS:-/bin/start_screen.sh}
PLUG=${KT_TEST_PLUG:-/var/opt/hmi/data/rw/Plugins}/KombiMenu    # менюто: HMI плъгин
PLUG_FILES="libKombiMenu.so KombiMenu.manifest KombiMenu_ALL_Texts.zip"
MARK='kombitext boot hook'
HOOK="[ -f $DD/boot.sh ] && /bin/ksh $DD/boot.sh > /dev/null 2>&1 &   # $MARK"

size_of() { set -- $(ls -l "$1" 2> /dev/null); echo "$5"; }    # без awk: на hu-omap го няма

if [ "$1" = install ]; then
    SRC=${0%/*}
    [ "$SRC" = "$0" ] && SRC=.
    case "$(uname -n)" in
        hu-jacinto*) T=/net/hu-omap$D ;;
        *) T=$D ;;
    esac
    mkdir -p "$T" || { echo "Не мога да създам $T"; exit 1; }
    [ "$(cd "$SRC" && pwd)" = "$(cd "$T" && pwd)" ] && SAME=1 || SAME=
    for f in libkombitext.so kombitext.sh boot.sh $PLUG_FILES KombiMenu.xml KombiMenu-vehicle.xml; do
        [ -n "$SAME" ] && continue
        case "$f" in libkombitext.so|kombitext.sh) ;; *) [ -f "$SRC/$f" ] || continue ;; esac
        cp "$SRC/$f" "$T/$f" || { echo "Не мога да копирам $f"; exit 1; }
        a=$(size_of "$SRC/$f"); b=$(size_of "$T/$f")
        [ "$a" = "$b" ] || { echo "Размерът на $f не съвпада ($a / $b)"; exit 1; }
    done
    rm -f "$T/libKombiText.so" "$T/KombiText.manifest" "$T/KombiText.xml" "$T/KombiText-vehicle.xml" "$T/KombiText_ALL_Texts.zip"
    chmod 755 "$T/libkombitext.so" "$T/kombitext.sh"
    [ -f "$T/boot.sh" ] && chmod 755 "$T/boot.sh"
    ls -l "$T"    # размери: libkombitext.so трябва да е като в SHA256SUMS / в zip-а
    echo "Инсталирано в $D"
    case "$(uname -n)" in
        hu-jacinto*) exec on -f hu-omap /bin/sh "$D/kombitext.sh" probe ;;
        *) exec /bin/sh "$D/kombitext.sh" probe ;;
    esac
fi

# всичко останало върви на hu-omap (там е HMI и оттам се стига до километража)
case "$(uname -n)" in
    hu-jacinto*) exec on -f hu-omap /bin/sh "$D/kombitext.sh" "$@" ;;
esac
[ -f "$LIB" ] || { echo "Няма $LIB: първо install"; exit 1; }
# връзката през MOST (most.h) отваря libsys_dsi_base.cpp-ne.so.4, а нейните библиотеки са в /opt/sys/lib
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}/opt/sys/lib"

# стрелките: "ОСНОВНА СЛЕДВАЩИ БЕЗ_ЛЕНТИ" (KT_DIR, KT_DIR_NEXT, KT_NOLANES); файлът arrows пази избрания вариант
variant() {    # variant N -> AD AN AL
    case "$1" in
        1) AD=1;   AN=;    AL=1 ;;     # само без лентите
        2) AD=0;   AN=0;   AL=1 ;;
        3) AD=255; AN=255; AL=1 ;;
        4) AD=10;  AN=10;  AL=1 ;;     # флагче "финал" вместо стрелка
        *) AD=;    AN=;    AL= ;;
    esac
}
v=; [ -f "$D/arrows" ] && read -r v < "$D/arrows"
variant "$v"
export KT_DIR="$AD" KT_DIR_NEXT="$AN" KT_NOLANES="$AL"
# числото под текста: KT_NUM (empty / space) и мерната единица KT_UNIT (2 не е km/mi/m/yd/ft: може да не показва нищо)
numvar() {    # numvar N -> NN NU
    case "$1" in
        1) NN=empty; NU= ;;
        2) NN=space; NU= ;;
        3) NN=;      NU=2 ;;
        4) NN=empty; NU=2 ;;
        *) NN=;      NU= ;;
    esac
}
v=; [ -f "$D/number" ] && read -r v < "$D/number"
numvar "$v"
export KT_NUM="$NN" KT_UNIT="$NU"

write_file() {    # write_file ТЕКСТ [ЧИСЛО]
    printf '%s\n%s\n' "$1" "${2:-0}" > "$FILE"
}
is_running() {    # флагът е там и логът не казва, че е спряло (без grep \|: QNX grep не го поддържа)
    [ -f "$FILE" ] || [ -f "$RUN" ] || return 1
    p=
    [ -f "$PIDF" ] && read -r p < "$PIDF"
    case "$p" in ''|*[!0-9]*) ;; *) kill -0 "$p" 2> /dev/null || { rm -f "$FILE" "$RUN"; return 1; } ;; esac   # умрял без да пише
    case "$(cat "$LOG" 2>/dev/null)" in
        *край*|*"НЕ успя"*|*"няма връзка"*|*"не прие"*|*"KT_"*) rm -f "$FILE" "$RUN"; return 1 ;;
    esac
    return 0
}

# --- автоматичен старт: един ред след първия в /bin/start_screen.sh (както CarPlay Advanced), пуска boot.sh на заден план ---
# Новият файл се прави настрана, проверява се (различава се само с нашия ред, ksh -n го чете) и се слага с едно преименуване.
# Копие на оригинала: $D/backup/start_screen.sh.orig (взима се веднъж), на последния преди промяна: start_screen.sh.before
ss_put() {    # ss_put НОВ: слага НОВ на мястото на $SS
    ${KT_TEST_KSH:-ksh} -n "$1" > /dev/null 2>&1 || { echo "Новият $SS не минава ksh -n: не е променен"; return 1; }
    tmp=${SS%/*}/.start_screen.sh.kombitext
    if ! cp "$1" "$tmp" 2> /dev/null; then
        rm -f "$tmp" 2> /dev/null
        mp=
        df -P "$SS" 2> /dev/null | { read -r h; read -r a b c d e mp; echo "$mp"; } > "$D/backup/mp" && read -r mp < "$D/backup/mp"   # без awk: на hu-omap го няма
        case "$mp" in /*) ;; *) mp=/fs/sda0 ;; esac
        echo "Отварям $mp за запис (mount -o remount rw, както CarPlay Advanced)"
        mount -o remount rw "$mp" || { echo "Не мога да отворя $mp за запис: $SS не е променен"; return 1; }
        cp "$1" "$tmp" || { echo "Не мога да пиша до $SS: не е променен"; return 1; }
    fi
    diff "$1" "$tmp" > /dev/null 2>&1 || { rm -f "$tmp"; echo "Копието не съвпада: $SS не е променен"; return 1; }
    chmod 755 "$tmp"
    mv -f "$tmp" "$SS" || { rm -f "$tmp"; echo "Не мога да сменя $SS"; return 1; }
    diff "$1" "$SS" > /dev/null 2>&1 || { echo "ВНИМАНИЕ: $SS не е какъвто трябва; върни го: cp $D/backup/start_screen.sh.before $SS"; return 1; }
}
hook_on() {
    [ -f "$D/boot.sh" ] || { echo "Няма $D/boot.sh: качи го и пусни install"; return 1; }
    [ -f "$SS" ] || { echo "Няма $SS"; return 1; }
    if grep -q "$MARK" "$SS"; then echo "Редът вече е в $SS"; return 0; fi
    first=
    { IFS= read -r first || :; } < "$SS"
    case "$first" in '#!'*) ;; *) echo "$SS не започва с #!: не е променен"; return 1 ;; esac
    mkdir -p "$D/backup" || return 1
    [ -f "$D/backup/start_screen.sh.orig" ] || cp "$SS" "$D/backup/start_screen.sh.orig" || return 1
    cp "$SS" "$D/backup/start_screen.sh.before" || return 1
    new=$D/backup/start_screen.sh.new
    { IFS= read -r skipped || :; echo "$first"; echo "$HOOK"; cat; } < "$SS" > "$new"
    grep -v "$MARK" "$new" > "$D/backup/start_screen.sh.check"
    diff "$D/backup/start_screen.sh.check" "$SS" > /dev/null 2>&1 || { echo "Новият $SS би се различавал с повече от един ред: не е променен"; return 1; }
    ss_put "$new" || return 1
    echo "Редът е добавен в $SS (копие: $D/backup/start_screen.sh.before)"
}
hook_off() {
    [ -f "$SS" ] || return 0
    grep -q "$MARK" "$SS" || { echo "Редът го няма в $SS"; return 0; }
    mkdir -p "$D/backup" || return 1
    cp "$SS" "$D/backup/start_screen.sh.before" || return 1
    new=$D/backup/start_screen.sh.new
    grep -v "$MARK" "$SS" > "$new"
    a=$(grep -c '' "$SS"); b=$(grep -c '' "$new")
    [ "$b" -gt 0 ] && [ $((a - b)) -eq 1 ] || { echo "Махането на реда би сменило повече: $SS не е променен"; return 1; }
    ss_put "$new" || return 1
    echo "Редът е махнат от $SS"
}

# --- менюто "Километраж": папка в Plugins, HMI-то я зарежда при следващото си пускане ---
menu_on() {    # menu_on КЪДЕ (KombiMenu.xml = Навигация, KombiMenu-vehicle.xml = Моят автомобил)
    menu_old
    for f in $PLUG_FILES "$1"; do
        [ -f "$D/$f" ] || { echo "Няма $D/$f: качи новата версия (install.bat)"; return 1; }
    done
    [ -d "$PLUG" ] && rm -rf "$D/menu-old" && mv "$PLUG" "$D/menu-old"
    mkdir -p "$PLUG.new" || return 1
    for f in $PLUG_FILES; do cp "$D/$f" "$PLUG.new/$f" || { rm -rf "$PLUG.new"; return 1; }; done
    cp "$D/$1" "$PLUG.new/KombiMenu.xml" || { rm -rf "$PLUG.new"; return 1; }
    for f in $PLUG_FILES KombiMenu.xml; do
        g=$D/$f; [ "$f" = KombiMenu.xml ] && g=$D/$1
        [ "$(size_of "$g")" = "$(size_of "$PLUG.new/$f")" ] || { echo "Копието на $f не съвпада"; rm -rf "$PLUG.new"; return 1; }
    done
    chmod 755 "$PLUG.new/libKombiMenu.so"
    mv "$PLUG.new" "$PLUG" || return 1
    rm -rf "$D/menu-old"
    ls -l "$PLUG"
    # командите от менюто ги изпълнява пазачът boot.sh (HMI-то не може да пуска kombitext.sh): редът в start_screen.sh и пазачът сега
    echo 1 > "$D/menu"
    hook_on || return 1
    watcher
}
watcher() {    # пазачът и сега (ако вече върви, новият излиза сам); stop от преди се зачита
    ( trap '' HUP; KT_BOOT_DELAY=0 KT_BOOT_KEEP_PAUSE=1 ${KT_TEST_KSH:-/bin/ksh} "$D/boot.sh" < /dev/null > /dev/null 2>&1 & )
}
menu_old() {    # до 10.12: менюто се казваше KombiText (същото име като libkombitext.so в Windows: двата файла се презаписваха)
    O=${PLUG%/*}/KombiText
    [ -d "$O" ] || return 0
    rm -rf "$D/menu-kombitext-old"
    mv "$O" "$D/menu-kombitext-old" && echo "Старото меню $O е махнато (копие: $D/menu-kombitext-old)"
}
menu_off() {
    menu_old
    rm -f "$D/menu" "$D/kombitext.cmd"
    [ -f "$D/autostart" ] || hook_off
    [ -d "$PLUG" ] || { echo "Менюто не е инсталирано"; return 0; }
    rm -rf "$D/menu-off"
    mv "$PLUG" "$D/menu-off" && echo "Менюто е махнато от Plugins (копие: $D/menu-off)"
}

case "$1" in
    restart)
        rm -f "$FILE" "$RUN" "$PAUSE"
        p=; [ -f "$PIDF" ] && read -r p < "$PIDF"
        case "$p" in ''|*[!0-9]*) ;; *) i=0; while kill -0 "$p" 2> /dev/null && [ $i -lt 10 ]; do sleep 1; i=$((i + 1)); done ;; esac
        exec /bin/sh "$D/kombitext.sh" engine "${2:-coolant,intake,volt}" ;;
    menu)
        case "$2" in
            on|vehicle) menu_on KombiMenu-vehicle.xml || exit 1; W="Моят автомобил" ;;
            nav) menu_on KombiMenu.xml || exit 1; W="Навигация" ;;
            off) menu_off || exit 1; W= ;;
            *) [ -d "$PLUG" ] && echo "Менюто е инсталирано: $PLUG" || echo "Менюто не е инсталирано"
               cat "$SHM/kombitext.menu.log" 2> /dev/null
               echo "--- пазачът:"; cat "$BLOG" 2> /dev/null; exit 0 ;;
        esac
        [ -n "$W" ] && echo "Менюто \"Километраж\" е в Plugins ($W)." && echo "Отметките ги прилага пазачът до 2 s."
        echo "Важи след рестарт на мултимедията: задръж копчето за звука, докато екранът угасне и тръгне отново." ;;
    running)
        is_running ;;
    autostart)
        case "$2" in
            on)
                items=${3:-coolant,intake,volt}
                echo "$items" > "$D/autostart" || exit 1
                hook_on || { rm -f "$D/autostart"; exit 1; }
                echo "Автоматичен старт: engine $items при всяко пускане на мултимедията. Изключване: autostart off"
                watcher
                sleep 3
                cat "$BLOG" 2> /dev/null ;;
            off)
                rm -f "$D/autostart"
                if [ -f "$D/menu" ]; then echo "(редът в $SS остава заради менюто)"; else hook_off || exit 1; fi
                echo "Автоматичният старт е изключен (engine, ако работи, спира със stop)." ;;
            '')
                if [ -f "$D/autostart" ] && grep -q "$MARK" "$SS" 2> /dev/null; then
                    echo "Автоматичен старт: ВКЛЮЧЕН ($(cat "$D/autostart"))"
                elif grep -q "$MARK" "$SS" 2> /dev/null; then
                    echo "Автоматичен старт: изключен (редът е в $SS, но няма $D/autostart)"
                else
                    echo "Автоматичен старт: изключен"
                fi
                [ -f "$PAUSE" ] && echo "Спрян със stop до следващото пускане на мултимедията (продължава с engine)."
                is_running && echo "engine работи сега." || echo "engine не работи сега."
                cat "$BLOG" 2> /dev/null ;;
            *)
                echo 'Употреба: autostart on [coolant,intake,volt] | autostart off | autostart'; exit 1 ;;
        esac ;;
    probe)
        KT_MODE=probe LD_PRELOAD=$LIB /bin/cat ;;
    show)
        [ -n "$2" ] || { echo 'Употреба: show "ТЕКСТ" [секунди] [число]'; exit 1; }
        KT_MODE=show KT_TEXT="$2" KT_SECONDS="${3:-20}" KT_DIST="${4:-0}" LD_PRELOAD=$LIB /bin/cat ;;
    start)
        if is_running; then echo "Вече работи; смени текста с set или спри със stop"; exit 1; fi
        write_file "${2:-kombitext}" "$3"
        ( trap '' HUP; KT_MODE=show KT_FILE=$FILE KT_SECONDS=0 LD_PRELOAD=$LIB /bin/cat < /dev/null > "$LOG" 2>&1 & echo $! > "$PIDF" )
        sleep 2
        cat "$LOG" ;;
    set)
        [ -n "$2" ] || { echo 'Употреба: set "ТЕКСТ" [число]'; exit 1; }
        [ -f "$FILE" ] || { echo "Не работи: първо start"; exit 1; }
        write_file "$2" "$3" ;;
    engine)
        if is_running; then echo "Вече работи; спри със stop"; exit 1; fi
        rm -f "$PAUSE"
        echo 1 > "$RUN"
        ( trap '' HUP; KT_MODE=engine KT_FILE=$RUN KT_ITEMS="${2:-oil,coolant}" LD_PRELOAD=$LIB /bin/cat < /dev/null > "$LOG" 2>&1 & echo $! > "$PIDF" )
        sleep 4
        cat "$LOG" ;;
    obd)
        KT_MODE=obd KT_PID="${2:-05}" LD_PRELOAD=$LIB /bin/cat ;;
    most)
        shift
        KT_MODE=most KT_REQ="${*:-0100 0105 010F 0142 015C 22F405}" LD_PRELOAD=$LIB /bin/cat < /dev/null ;;
    stop)
        [ -f "$D/autostart" ] && echo 1 > "$PAUSE" && echo "(автоматичният старт чака до следващото пускане на мултимедията или до engine)"
        rm -f "$FILE" "$RUN"
        sleep 3
        cat "$LOG" 2>/dev/null ;;
    demo)
        sh "$D/kombitext.sh" start "Здравей!" 1 || exit 1
        sleep 5; write_file "BMW G31 520d" 2
        sleep 5; write_file "Час $(date +%H:%M)" 3
        sleep 5; write_file "kombitext работи" 4
        sleep 5; sh "$D/kombitext.sh" stop ;;
    clear)
        rm -f "$FILE" "$RUN"
        sleep 2
        KT_MODE=clear LD_PRELOAD=$LIB /bin/cat ;;
    log)
        cat "$LOG" 2>/dev/null || echo "Няма лог" ;;
    arrows)
        case "$2" in
            '')
                is_running && { echo "Спирам engine за пробата (после: restart)"; rm -f "$FILE" "$RUN"; sleep 3; }
                for n in 1 2 3 4; do
                    variant $n
                    echo "Вариант $n (KT_DIR=$AD KT_DIR_NEXT=$AN KT_NOLANES=$AL)"
                    KT_DIR="$AD" KT_DIR_NEXT="$AN" KT_NOLANES="$AL" KT_MODE=show KT_TEXT="Вариант $n" KT_SECONDS=12 KT_DIST=0 LD_PRELOAD=$LIB /bin/cat < /dev/null
                done
                echo "Кой вариант беше без стрелки? Избери го с: arrows N" ;;
            1|2|3|4) echo "$2" > "$D/arrows" && echo "Вариант $2 за engine и show." ;;
            off|0) rm -f "$D/arrows"; echo "Стрелките както досега." ;;
            *) echo 'Употреба: arrows | arrows 1..4 | arrows off'; exit 1 ;;
        esac
        if [ -n "$2" ] && is_running; then
            items=; [ -f "$D/items" ] && read -r items < "$D/items"
            ( trap '' HUP; /bin/sh "$D/kombitext.sh" restart "${items:-coolant,intake,volt}" < /dev/null > /dev/null 2>&1 & )
            echo "engine тръгва наново с новите стрелки."
        fi ;;
    number)
        case "$2" in
            '')
                is_running && { echo "Спирам engine за пробата (после: restart)"; rm -f "$FILE" "$RUN"; sleep 3; }
                for n in 1 2 3 4; do
                    numvar $n
                    echo "Вариант $n (KT_NUM=$NN KT_UNIT=$NU)"
                    KT_NUM="$NN" KT_UNIT="$NU" KT_MODE=show KT_TEXT="Вариант $n" KT_SECONDS=12 KT_DIST=34 LD_PRELOAD=$LIB /bin/cat < /dev/null
                done
                echo "Кой вариант беше без число? Избери го с: number N" ;;
            1|2|3|4) echo "$2" > "$D/number" && echo "Вариант $2 за числото." ;;
            off|0) rm -f "$D/number"; echo "Числото както досега." ;;
            *) echo 'Употреба: number | number 1..4 | number off'; exit 1 ;;
        esac
        if [ -n "$2" ] && is_running; then
            items=; [ -f "$D/items" ] && read -r items < "$D/items"
            ( trap '' HUP; /bin/sh "$D/kombitext.sh" restart "${items:-coolant,intake,volt}" < /dev/null > /dev/null 2>&1 & )
            echo "engine тръгва наново."
        fi ;;
    uninstall)
        menu_off
        rm -f "$D/autostart"
        hook_off || { echo "Не изтривам нищо, докато редът е в $SS"; exit 1; }
        rm -f "$FILE" "$RUN"; sleep 3
        rm -rf "$D" "$LOG" "$PAUSE" "$BLOG" "$PIDF"
        echo "Изтрито" ;;
    *)
        sed -n '2,28p' "$0" ;;
esac
KT_FILE_END
cat > boot.sh <<'KT_FILE_END'
#!/bin/ksh
# kombitext boot.sh — автоматичен старт на "engine" при всяко пускане на мултимедията (kombitext.sh autostart on).
#
# Пуска се от един ред в /bin/start_screen.sh, на заден план, така че зареждането не го чака и не зависи от него.
# При зареждане /var още го няма (връзката я прави HMI-launcher-ът по-късно), затова флагът се чете от самия диск:
# /fs/sda1/opt/hmi/data/ID5/kombitext е същата папка като /var/opt/hmi/data/rw/kombitext.
#
# Пазач: докато има файл autostart, на всеки 30 s проверява дали engine работи и ако не, го пуска (след сън на колата, ако
# километражът или шлюзът още не отговарят и т.н.). Показателите са в autostart (напр. coolant,intake,volt).
# Менюто "Километраж" (файл menu, от kombitext.sh menu on): на всеки 2 s изпълнява командите, които менюто е записало в
# kombitext.cmd (HMI-то само не може да пуска kombitext.sh). Пазачът върви, докато има autostart или menu.
#   kombitext.sh stop           спира до следващото пускане на мултимедията (или до engine)
#   kombitext.sh autostart off  маха реда от start_screen.sh и файла autostart; пазачът спира до 30 s
DD=${KT_TEST_DD:-/fs/sda1/opt/hmi/data/ID5/kombitext}   # KT_TEST_*: само за тестовете
D=${KT_TEST_D:-/var/opt/hmi/data/rw/kombitext}
SHM=${KT_TEST_SHM:-/dev/shmem}
BLOG=$SHM/kombitext.boot.log
PAUSE=$SHM/kombitext.paused
PID=$SHM/kombitext.boot.pid
EVERY=${KT_TEST_EVERY:-30}
TICK=${KT_TEST_TICK:-2}
CMD=$D/kombitext.cmd
log() { echo "$(date +%H:%M:%S) $*" >> $BLOG; }

wanted() { [ -f $DD/autostart ] || [ -f $DD/menu ]; }
wanted || exit 0
if [ -f $PID ]; then                          # един пазач стига
    old=
    read -r old < $PID
    case "$old" in ''|*[!0-9]*) ;; *) kill -0 "$old" 2> /dev/null && exit 0 ;; esac
fi
echo $$ > $PID
[ -n "$KT_BOOT_KEEP_PAUSE" ] || rm -f $PAUSE
log "старт"
i=0
while [ ! -f $D/kombitext.sh ]; do          # /var идва с HMI
    i=$((i + 1))
    if [ $i -gt 120 ]; then log "$D не се появи за 10 минути: спирам"; rm -f $PID; exit 0; fi
    sleep 5
done
sleep ${KT_BOOT_DELAY:-20}                   # километражът и HMI да са готови

NL='
'
sh_() { ${KT_TEST_SH:-/bin/sh} $D/kombitext.sh "$@"; }
menu_cmds() {    # командите от менюто, по ред; само познатите думи
    [ -f $CMD ] || return 0
    mv -f $CMD $CMD.run 2> /dev/null || return 0
    while read -r c a b; do
        case "$a$b" in *[!a-z,]*) log "менюто: странна команда: $c $a $b"; continue ;; esac
        case "$c $a" in
            "engine "*|"restart "*|"stop "|"autostart on")
                log "менюто: $c $a $b"
                out=$(sh_ $c $a $b 2>&1 < /dev/null)
                log "  ${out##*$NL}" ;;
            *) log "менюто: непозната команда: $c $a $b" ;;
        esac
    done < $CMD.run
    rm -f $CMD.run
}
rm -f $CMD $CMD.run                          # стари натискания отпреди рестарта

fails=0
left=0
while wanted; do
    menu_cmds
    if [ $left -le 0 ]; then
        left=$EVERY
        if [ -f $DD/autostart ] && [ ! -f $PAUSE ] && ! sh_ running; then
            items=
            read -r items < $DD/autostart
            out=$(sh_ engine "${items:-coolant,intake,volt}" 2>&1)
            if sh_ running; then
                log "engine ${items:-coolant,intake,volt} пуснат"
                fails=0
            else
                fails=$((fails + 1))
                # в лога: първият неуспех и после всеки 20-и (около 10 минути), за да не расте
                case $fails in 1|*[02468]0) log "engine не тръгна (опит $fails): ${out##*$NL}" ;; esac
            fi
        fi
    fi
    sleep $TICK
    left=$((left - TICK))
done
log "няма autostart и меню: край"
rm -f $PID
exit 0
KT_FILE_END
cat > KombiMenu.manifest <<'KT_FILE_END'
<?xml version="1.0" encoding="utf-8"?>
<plugin>
	<name>KombiMenu</name>
	<type>App</type>
	<file>{pluginDir}/KombiMenu</file>
	<config>
		<autoStart>yes</autoStart>
		<dependencies>
			<pluginAppConnector>
				<type>Etch</type>
				<id>211</id>
				<asyncCallbacks>yes</asyncCallbacks>
			</pluginAppConnector>
		</dependencies>
		<parameters>
			<DescFile>{pluginDir}/KombiMenu.xml</DescFile>
			<TextDBFile>{pluginDir}/KombiMenu_ALL_Texts.zip</TextDBFile>
		</parameters>
	</config>
</plugin>
KT_FILE_END
cat > KombiMenu.xml <<'KT_FILE_END'
<?xml version="1.0" encoding="UTF-8"?>
<!-- KombiMenu (src/menu.cpp), generated by plugin/make_menu.py: entry in the Navigation menu.
     Checkboxes: raAction + raBoolModel, labels textIdModel (KombiMenu_ALL_Texts.zip). -->
<pluginApps>
  <pluginApp applicationType="Navigation" text="Километраж" textModel="10">
    <entryButton action="2" id="1" model="10" text="Километраж"/>
    <actions>
      <combinedAction id="2">
        <actions>
          <raAction id="3"/>
          <hmiAction id="4" target="20"/>
        </actions>
      </combinedAction>
      <raAction id="5"/>
      <raAction id="6"/>
      <raAction id="7"/>
      <raAction id="8"/>
      <raAction id="9"/>
      <raAction id="30"/>
      <raAction id="31"/>
    </actions>
    <models>
      <textIdModel id="10" textId="1"><synonyms/></textIdModel>
      <textIdModel id="11" textId="2"><synonyms/></textIdModel>
      <raBoolModel id="12"/>
      <textIdModel id="13" textId="3"><synonyms/></textIdModel>
      <raBoolModel id="14"/>
      <textIdModel id="15" textId="4"><synonyms/></textIdModel>
      <raBoolModel id="16"/>
      <textIdModel id="17" textId="5"><synonyms/></textIdModel>
      <raBoolModel id="18"/>
      <textIdModel id="19" textId="6"><synonyms/></textIdModel>
      <raBoolModel id="40"/>
      <textIdModel id="41" textId="7"><synonyms/></textIdModel>
      <raBoolModel id="42"/>
      <textIdModel id="43" textId="8"><synonyms/></textIdModel>
      <raBoolModel id="44"/>
    </models>
    <hmiStates>
      <hmiState id="20" text="Километраж" textModel="10">
        <components>
          <checkbox action="5" id="50" model="12" text="" textModel="11"/>
          <checkbox action="6" id="51" model="14" text="" textModel="13"/>
          <checkbox action="7" id="52" model="16" text="" textModel="15"/>
          <checkbox action="8" id="53" model="18" text="" textModel="17"/>
          <checkbox action="9" id="54" model="40" text="" textModel="19"/>
          <checkbox action="30" id="55" model="42" text="" textModel="41"/>
          <checkbox action="31" id="56" model="44" text="" textModel="43"/>
        </components>
      </hmiState>
    </hmiStates>
  </pluginApp>
</pluginApps>
KT_FILE_END
cat > KombiMenu-vehicle.xml <<'KT_FILE_END'
<?xml version="1.0" encoding="UTF-8"?>
<!-- KombiMenu (src/menu.cpp), generated by plugin/make_menu.py: entry in My Vehicle, where the ID6 apps are.
     Checkboxes: raAction + raBoolModel, labels textIdModel (KombiMenu_ALL_Texts.zip). -->
<pluginApps>
  <pluginApp applicationType="VehicleInformation" text="Километраж" textModel="10">
    <entryButton action="2" id="1" model="10" text="Километраж"/>
    <actions>
      <combinedAction id="2">
        <actions>
          <raAction id="3"/>
          <hmiAction id="4" target="20"/>
        </actions>
      </combinedAction>
      <raAction id="5"/>
      <raAction id="6"/>
      <raAction id="7"/>
      <raAction id="8"/>
      <raAction id="9"/>
      <raAction id="30"/>
      <raAction id="31"/>
    </actions>
    <models>
      <textIdModel id="10" textId="1"><synonyms/></textIdModel>
      <textIdModel id="11" textId="2"><synonyms/></textIdModel>
      <raBoolModel id="12"/>
      <textIdModel id="13" textId="3"><synonyms/></textIdModel>
      <raBoolModel id="14"/>
      <textIdModel id="15" textId="4"><synonyms/></textIdModel>
      <raBoolModel id="16"/>
      <textIdModel id="17" textId="5"><synonyms/></textIdModel>
      <raBoolModel id="18"/>
      <textIdModel id="19" textId="6"><synonyms/></textIdModel>
      <raBoolModel id="40"/>
      <textIdModel id="41" textId="7"><synonyms/></textIdModel>
      <raBoolModel id="42"/>
      <textIdModel id="43" textId="8"><synonyms/></textIdModel>
      <raBoolModel id="44"/>
    </models>
    <hmiStates>
      <hmiState id="20" text="Километраж" textModel="10">
        <components>
          <checkbox action="5" id="50" model="12" text="" textModel="11"/>
          <checkbox action="6" id="51" model="14" text="" textModel="13"/>
          <checkbox action="7" id="52" model="16" text="" textModel="15"/>
          <checkbox action="8" id="53" model="18" text="" textModel="17"/>
          <checkbox action="9" id="54" model="40" text="" textModel="19"/>
          <checkbox action="30" id="55" model="42" text="" textModel="41"/>
          <checkbox action="31" id="56" model="44" text="" textModel="43"/>
        </components>
      </hmiState>
    </hmiStates>
  </pluginApp>
</pluginApps>
KT_FILE_END
chmod 755 kombitext.sh boot.sh
echo "текстовите файлове: готово"
