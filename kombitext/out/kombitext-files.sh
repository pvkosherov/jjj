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
#     mon on | mon off | mon           "B47 Монитор" в Моят автомобил (Двигател и DPF на екрана): слага / маха / лог
#     monitor                          четенето за страниците (пуска го пазачът, щом страница е на екрана)
#     scan [от] [до] [блок]             кои номера (22 xxxx) отговарят, напр. scan 4280 42AF (само четене)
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
MON=${KT_TEST_PLUG:-/var/opt/hmi/data/rw/Plugins}/B47Mon    # "B47 Монитор": HMI плъгин
MON_FILES="libB47Mon.so B47Mon.manifest B47Mon.xml B47Mon_ALL_Images.zip"    # + KombiMenu_ALL_Texts.zip as B47Mon_ALL_Texts.zip
MPID=$SHM/b47mon.pid
MLOG=$SHM/b47mon.log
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
    for f in libkombitext.so kombitext.sh boot.sh $PLUG_FILES KombiMenu.xml KombiMenu-vehicle.xml $MON_FILES; do
        [ -n "$SAME" ] && continue
        case "$f" in libkombitext.so|kombitext.sh) ;; *) [ -f "$SRC/$f" ] || continue ;; esac
        cp "$SRC/$f" "$T/$f" || { echo "Не мога да копирам $f"; exit 1; }
        a=$(size_of "$SRC/$f"); b=$(size_of "$T/$f")
        [ "$a" = "$b" ] || { echo "Размерът на $f не съвпада ($a / $b)"; exit 1; }
    done
    rm -f "$T/libKombiText.so" "$T/KombiText.manifest" "$T/KombiText.xml" "$T/KombiText-vehicle.xml" "$T/KombiText_ALL_Texts.zip"
    chmod 755 "$T/libkombitext.so" "$T/kombitext.sh"
    [ -f "$T/libB47Mon.so" ] && chmod 755 "$T/libB47Mon.so"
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
    [ -f "$D/autostart" ] || [ -f "$D/mon" ] || hook_off
    [ -d "$PLUG" ] || { echo "Менюто не е инсталирано"; return 0; }
    rm -rf "$D/menu-off"
    mv "$PLUG" "$D/menu-off" && echo "Менюто е махнато от Plugins (копие: $D/menu-off)"
}

# --- "B47 Монитор": папка в Plugins (важи след рестарт на мултимедията); четенето го пуска пазачът boot.sh ---
mon_on() {
    for f in $MON_FILES KombiMenu_ALL_Texts.zip; do
        [ -f "$D/$f" ] || { echo "Няма $D/$f: качи новата версия (install.bat)"; return 1; }
    done
    [ -d "$MON" ] && rm -rf "$D/mon-old" && mv "$MON" "$D/mon-old"
    mkdir -p "$MON.new" || return 1
    for f in $MON_FILES; do
        cp "$D/$f" "$MON.new/$f" || { rm -rf "$MON.new"; return 1; }
        [ "$(size_of "$D/$f")" = "$(size_of "$MON.new/$f")" ] || { echo "Копието на $f не съвпада"; rm -rf "$MON.new"; return 1; }
    done
    cp "$D/KombiMenu_ALL_Texts.zip" "$MON.new/B47Mon_ALL_Texts.zip" || { rm -rf "$MON.new"; return 1; }
    chmod 755 "$MON.new/libB47Mon.so"
    mv "$MON.new" "$MON" || return 1
    rm -rf "$D/mon-old"
    ls -l "$MON"
    echo 1 > "$D/mon"
    hook_on || return 1
    watcher
}
mon_off() {
    rm -f "$D/mon" "$SHM/b47mon.want"
    [ -f "$D/autostart" ] || [ -f "$D/menu" ] || hook_off
    [ -d "$MON" ] || { echo "B47 Монитор не е инсталиран"; return 0; }
    rm -rf "$D/mon-off"
    mv "$MON" "$D/mon-off" && echo "B47 Монитор е махнат от Plugins (копие: $D/mon-off)"
}
mon_running() {    # четенето за страниците върви отделно (не в engine)
    p=
    [ -f "$MPID" ] && read -r p < "$MPID"
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$p" 2> /dev/null
}
mon_stop() {    # engine поема страниците: едно четене през MOST наведнъж
    mon_running || return 0
    read -r p < "$MPID"
    kill "$p" 2> /dev/null
    i=0; while kill -0 "$p" 2> /dev/null && [ $i -lt 5 ]; do sleep 1; i=$((i + 1)); done
}

case "$1" in
    mon)
        case "$2" in
            on) mon_on || exit 1
                echo "\"B47 Монитор\" е в Plugins (Моят автомобил)."
                echo "Важи след рестарт на мултимедията: задръж копчето за звука, докато екранът угасне и тръгне отново." ;;
            off) mon_off || exit 1 ;;
            *) [ -d "$MON" ] && echo "B47 Монитор е инсталиран: $MON" || echo "B47 Монитор не е инсталиран"
               mon_running && echo "Четенето за страниците върви (отделно)." || { is_running && echo "Четенето за страниците е в engine." || echo "Четенето за страниците не върви."; }
               [ -f "$SHM/b47mon.want" ] && echo "Страница на екрана: $(cat "$SHM/b47mon.want")"
               echo "--- последните стойности:"; cat "$SHM/b47mon.txt" 2> /dev/null
               echo "--- лог:"; cat "$MLOG" 2> /dev/null
               echo "--- плъгинът:"; tail -n 25 "$SHM/b47mon.plugin.log" 2> /dev/null
               echo "--- пазачът:"; tail -n 8 "$SHM/kombitext.boot.log" 2> /dev/null ;;
        esac ;;
    monitor)
        is_running && exit 0          # engine чете и за страниците
        mon_running && exit 0
        ( trap '' HUP; KT_MODE=monitor KT_SHM="$SHM" KT_RUN="$RUN" LD_PRELOAD=$LIB /bin/cat < /dev/null > "$MLOG" 2>&1 & echo $! > "$MPID" )
        sleep 1
        cat "$MLOG" ;;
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
                if [ -f "$D/menu" ] || [ -f "$D/mon" ]; then echo "(редът в $SS остава заради менюто)"; else hook_off || exit 1; fi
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
        mon_stop
        ( trap '' HUP; KT_MODE=engine KT_SHM="$SHM" KT_FILE=$RUN KT_ITEMS="${2:-oil,coolant}" LD_PRELOAD=$LIB /bin/cat < /dev/null > "$LOG" 2>&1 & echo $! > "$PIDF" )
        sleep 4
        cat "$LOG" ;;
    obd)
        KT_MODE=obd KT_PID="${2:-05}" LD_PRELOAD=$LIB /bin/cat ;;
    scan)
        KT_MODE=scan KT_SCAN_FROM="${2:-4280}" KT_SCAN_TO="${3:-42AF}" KT_SCAN_ECU="${4:-12}" LD_PRELOAD=$LIB /bin/cat < /dev/null ;;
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
        mon_off
        mon_stop
        menu_off
        rm -f "$D/autostart"
        hook_off || { echo "Не изтривам нищо, докато редът е в $SS"; exit 1; }
        rm -f "$FILE" "$RUN"; sleep 3
        rm -rf "$D" "$LOG" "$PAUSE" "$BLOG" "$PIDF"
        echo "Изтрито" ;;
    *)
        sed -n '2,31p' "$0" ;;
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
# kombitext.cmd (HMI-то само не може да пуска kombitext.sh). "B47 Монитор" (файл mon): щом страница е на екрана
# (b47mon.want), пуска четенето за нея (kombitext.sh monitor), ако engine не чете и за нея. Пазачът върви, докато има autostart,
# menu или mon.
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

wanted() { [ -f $DD/autostart ] || [ -f $DD/menu ] || [ -f $DD/mon ]; }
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
    if [ -f $DD/mon ] && [ -f $SHM/b47mon.want ]; then
        mp=
        [ -f $SHM/b47mon.pid ] && read -r mp < $SHM/b47mon.pid
        case "$mp" in ''|*[!0-9]*) mp= ;; esac
        if ! { [ -n "$mp" ] && kill -0 "$mp" 2> /dev/null; } && ! sh_ running; then
            log "B47 Монитор: страница на екрана, пускам четенето"
            sh_ monitor > /dev/null 2>&1
        fi
    fi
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
log "няма autostart, меню и монитор: край"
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
cat > B47Mon.manifest <<'KT_FILE_END'
<?xml version="1.0" encoding="utf-8"?>
<plugin>
	<name>B47Mon</name>
	<type>App</type>
	<file>{pluginDir}/B47Mon</file>
	<config>
		<autoStart>yes</autoStart>
		<dependencies>
			<pluginAppConnector>
				<type>Etch</type>
				<id>212</id>
				<asyncCallbacks>yes</asyncCallbacks>
			</pluginAppConnector>
		</dependencies>
		<parameters>
			<DescFile>{pluginDir}/B47Mon.xml</DescFile>
			<TextDBFile>{pluginDir}/B47Mon_ALL_Texts.zip</TextDBFile>
			<ImageDBFile>{pluginDir}/B47Mon_ALL_Images.zip</ImageDBFile>
		</parameters>
	</config>
</plugin>
KT_FILE_END
cat > B47Mon.xml <<'KT_FILE_END'
<?xml version="1.0" encoding="utf-8"?>
<!-- B47 Монитор (src/b47mon.cpp), generated by plugin/make_b47mon.py -->
<pluginApps>
  <pluginApp applicationType="VehicleInformation" applicationWeight="222" text="B47" textModel="10">
    <entryButton id="1" action="10" model="10" text="B47" />
    <actions>
      <hmiAction id="10" target="100" />
      <combinedAction id="1031">
        <actions>
          <raAction id="31" />
          <hmiAction id="2031" target="101" />
        </actions>
      </combinedAction>
      <combinedAction id="1032">
        <actions>
          <raAction id="32" />
          <hmiAction id="2032" target="102" />
        </actions>
      </combinedAction>
      <combinedAction id="1033">
        <actions>
          <raAction id="33" />
          <hmiAction id="2033" target="103" />
        </actions>
      </combinedAction>
      <combinedAction id="1034">
        <actions>
          <raAction id="34" />
          <hmiAction id="2034" target="104" />
        </actions>
      </combinedAction>
      <combinedAction id="1035">
        <actions>
          <raAction id="35" />
          <hmiAction id="2035" target="105" />
        </actions>
      </combinedAction>
      <combinedAction id="1036">
        <actions>
          <raAction id="36" />
          <hmiAction id="2036" target="106" />
        </actions>
      </combinedAction>
      <combinedAction id="1037">
        <actions>
          <raAction id="37" />
          <hmiAction id="2037" target="107" />
        </actions>
      </combinedAction>
      <combinedAction id="1038">
        <actions>
          <raAction id="38" />
          <hmiAction id="2038" target="108" />
        </actions>
      </combinedAction>
      <combinedAction id="1039">
        <actions>
          <raAction id="39" />
          <hmiAction id="2039" target="109" />
        </actions>
      </combinedAction>
      <combinedAction id="1040">
        <actions>
          <raAction id="40" />
          <hmiAction id="2040" target="110" />
        </actions>
      </combinedAction>
    </actions>
    <models>
      <textIdModel id="10" textId="21"><synonyms/></textIdModel>
      <textIdModel id="11" textId="22"><synonyms/></textIdModel>
      <textIdModel id="12" textId="23"><synonyms/></textIdModel>
      <textIdModel id="13" textId="24"><synonyms/></textIdModel>
      <textIdModel id="14" textId="25"><synonyms/></textIdModel>
      <textIdModel id="15" textId="26"><synonyms/></textIdModel>
      <textIdModel id="16" textId="27"><synonyms/></textIdModel>
      <textIdModel id="17" textId="28"><synonyms/></textIdModel>
      <textIdModel id="18" textId="29"><synonyms/></textIdModel>
      <textIdModel id="19" textId="30"><synonyms/></textIdModel>
      <textIdModel id="20" textId="31"><synonyms/></textIdModel>
      <textIdModel id="150" textId="150"><synonyms/></textIdModel>
      <textIdModel id="151" textId="151"><synonyms/></textIdModel>
      <textIdModel id="152" textId="152"><synonyms/></textIdModel>
      <textIdModel id="153" textId="153"><synonyms/></textIdModel>
      <textIdModel id="154" textId="154"><synonyms/></textIdModel>
      <textIdModel id="155" textId="155"><synonyms/></textIdModel>
      <textIdModel id="156" textId="156"><synonyms/></textIdModel>
      <textIdModel id="157" textId="157"><synonyms/></textIdModel>
      <textIdModel id="158" textId="158"><synonyms/></textIdModel>
      <textIdModel id="160" textId="160"><synonyms/></textIdModel>
      <textIdModel id="161" textId="161"><synonyms/></textIdModel>
      <textIdModel id="162" textId="162"><synonyms/></textIdModel>
      <textIdModel id="163" textId="163"><synonyms/></textIdModel>
      <textIdModel id="164" textId="164"><synonyms/></textIdModel>
      <textIdModel id="165" textId="165"><synonyms/></textIdModel>
      <textIdModel id="166" textId="166"><synonyms/></textIdModel>
      <textIdModel id="167" textId="167"><synonyms/></textIdModel>
      <textIdModel id="170" textId="170"><synonyms/></textIdModel>
      <textIdModel id="171" textId="171"><synonyms/></textIdModel>
      <textIdModel id="172" textId="172"><synonyms/></textIdModel>
      <textIdModel id="173" textId="173"><synonyms/></textIdModel>
      <textIdModel id="174" textId="174"><synonyms/></textIdModel>
      <textIdModel id="175" textId="175"><synonyms/></textIdModel>
      <textIdModel id="176" textId="176"><synonyms/></textIdModel>
      <textIdModel id="177" textId="177"><synonyms/></textIdModel>
      <textIdModel id="178" textId="178"><synonyms/></textIdModel>
      <textIdModel id="180" textId="180"><synonyms/></textIdModel>
      <textIdModel id="181" textId="181"><synonyms/></textIdModel>
      <textIdModel id="182" textId="182"><synonyms/></textIdModel>
      <textIdModel id="183" textId="183"><synonyms/></textIdModel>
      <textIdModel id="184" textId="184"><synonyms/></textIdModel>
      <textIdModel id="185" textId="185"><synonyms/></textIdModel>
      <textIdModel id="186" textId="186"><synonyms/></textIdModel>
      <textIdModel id="187" textId="187"><synonyms/></textIdModel>
      <textIdModel id="188" textId="188"><synonyms/></textIdModel>
      <textIdModel id="190" textId="190"><synonyms/></textIdModel>
      <textIdModel id="191" textId="191"><synonyms/></textIdModel>
      <textIdModel id="192" textId="192"><synonyms/></textIdModel>
      <textIdModel id="193" textId="193"><synonyms/></textIdModel>
      <textIdModel id="200" textId="200"><synonyms/></textIdModel>
      <textIdModel id="201" textId="201"><synonyms/></textIdModel>
      <textIdModel id="202" textId="202"><synonyms/></textIdModel>
      <textIdModel id="210" textId="210"><synonyms/></textIdModel>
      <textIdModel id="211" textId="211"><synonyms/></textIdModel>
      <textIdModel id="220" textId="220"><synonyms/></textIdModel>
      <textIdModel id="221" textId="221"><synonyms/></textIdModel>
      <textIdModel id="222" textId="222"><synonyms/></textIdModel>
      <textIdModel id="223" textId="223"><synonyms/></textIdModel>
      <textIdModel id="224" textId="224"><synonyms/></textIdModel>
      <textIdModel id="230" textId="230"><synonyms/></textIdModel>
      <textIdModel id="231" textId="231"><synonyms/></textIdModel>
      <textIdModel id="232" textId="232"><synonyms/></textIdModel>
      <textIdModel id="233" textId="233"><synonyms/></textIdModel>
      <textIdModel id="234" textId="234"><synonyms/></textIdModel>
      <textIdModel id="235" textId="235"><synonyms/></textIdModel>
      <textIdModel id="236" textId="236"><synonyms/></textIdModel>
      <textIdModel id="240" textId="240"><synonyms/></textIdModel>
      <textIdModel id="241" textId="241"><synonyms/></textIdModel>
      <textIdModel id="242" textId="242"><synonyms/></textIdModel>
      <textIdModel id="243" textId="243"><synonyms/></textIdModel>
      <textIdModel id="301" textId="22"><synonyms/></textIdModel>
      <textIdModel id="302" textId="23"><synonyms/></textIdModel>
      <textIdModel id="303" textId="24"><synonyms/></textIdModel>
      <textIdModel id="304" textId="25"><synonyms/></textIdModel>
      <textIdModel id="305" textId="26"><synonyms/></textIdModel>
      <textIdModel id="306" textId="27"><synonyms/></textIdModel>
      <textIdModel id="307" textId="28"><synonyms/></textIdModel>
      <textIdModel id="308" textId="29"><synonyms/></textIdModel>
      <textIdModel id="309" textId="30"><synonyms/></textIdModel>
      <textIdModel id="310" textId="31"><synonyms/></textIdModel>
      <raDataModel id="49" modelType="Richtext" />
      <raDataModel id="50" modelType="Richtext" />
      <raDataModel id="51" modelType="Richtext" />
      <raDataModel id="52" modelType="Richtext" />
      <raDataModel id="53" modelType="Richtext" />
      <raDataModel id="54" modelType="Richtext" />
      <raDataModel id="55" modelType="Richtext" />
      <raDataModel id="56" modelType="Richtext" />
      <raDataModel id="57" modelType="Richtext" />
      <raDataModel id="58" modelType="Richtext" />
      <raDataModel id="60" modelType="Richtext" />
      <raDataModel id="61" modelType="Richtext" />
      <raDataModel id="62" modelType="Richtext" />
      <raDataModel id="63" modelType="Richtext" />
      <raDataModel id="64" modelType="Richtext" />
      <raDataModel id="65" modelType="Richtext" />
      <raDataModel id="66" modelType="Richtext" />
      <raDataModel id="67" modelType="Richtext" />
      <raDataModel id="70" modelType="Richtext" />
      <raDataModel id="71" modelType="Richtext" />
      <raDataModel id="72" modelType="Richtext" />
      <raDataModel id="73" modelType="Richtext" />
      <raDataModel id="74" modelType="Richtext" />
      <raDataModel id="75" modelType="Richtext" />
      <raDataModel id="76" modelType="Richtext" />
      <raDataModel id="77" modelType="Richtext" />
      <raDataModel id="78" modelType="Richtext" />
      <raDataModel id="80" modelType="Richtext" />
      <raDataModel id="81" modelType="Richtext" />
      <raDataModel id="82" modelType="Richtext" />
      <raDataModel id="83" modelType="Richtext" />
      <raDataModel id="84" modelType="Richtext" />
      <raDataModel id="85" modelType="Richtext" />
      <raDataModel id="86" modelType="Richtext" />
      <raDataModel id="87" modelType="Richtext" />
      <raDataModel id="88" modelType="Richtext" />
      <raDataModel id="90" modelType="Richtext" />
      <raDataModel id="91" modelType="Richtext" />
      <raDataModel id="92" modelType="Richtext" />
      <raDataModel id="93" modelType="Richtext" />
      <raDataModel id="100" modelType="Richtext" />
      <raDataModel id="101" modelType="Richtext" />
      <raDataModel id="102" modelType="Richtext" />
      <raDataModel id="110" modelType="Richtext" />
      <raDataModel id="111" modelType="Richtext" />
      <raDataModel id="120" modelType="Richtext" />
      <raDataModel id="121" modelType="Richtext" />
      <raDataModel id="122" modelType="Richtext" />
      <raDataModel id="123" modelType="Richtext" />
      <raDataModel id="124" modelType="Richtext" />
      <raDataModel id="130" modelType="Richtext" />
      <raDataModel id="131" modelType="Richtext" />
      <raDataModel id="132" modelType="Richtext" />
      <raDataModel id="133" modelType="Richtext" />
      <raDataModel id="134" modelType="Richtext" />
      <raDataModel id="135" modelType="Richtext" />
      <raDataModel id="136" modelType="Richtext" />
      <raDataModel id="140" modelType="Richtext" />
      <raDataModel id="141" modelType="Richtext" />
      <raDataModel id="142" modelType="Richtext" />
      <raDataModel id="143" modelType="Richtext" />
      <imageIdModel id="400" imageId="61000" />
      <imageIdModel id="401" imageId="61100" />
      <imageIdModel id="402" imageId="61100" />
      <imageIdModel id="403" imageId="61100" />
      <imageIdModel id="404" imageId="61100" />
      <imageIdModel id="405" imageId="61200" />
      <imageIdModel id="407" imageId="61400" />
      <imageIdModel id="406" imageId="61300" />
      <imageIdModel id="408" imageId="61300" />
      <imageIdModel id="409" imageId="61300" />
      <imageIdModel id="410" imageId="61300" />
    </models>
    <hmiStates>
      <hmiState id="100" text="B47" textModel="10">
        <components>
          <button id="111" action="1031" text="" model="301" />
          <button id="112" action="1032" text="" model="302" />
          <button id="113" action="1033" text="" model="303" />
          <button id="114" action="1034" text="" model="304" />
          <button id="115" action="1035" text="" model="305" />
          <button id="116" action="1036" text="" model="306" />
          <button id="117" action="1037" text="" model="307" />
          <button id="118" action="1038" text="" model="308" />
          <button id="119" action="1039" text="" model="309" />
          <button id="120" action="1040" text="" model="310" />
        </components>
      </hmiState>
      <hmiState id="101" parentId="100" text="Engine" textModel="11">
        <components>
          <label id="1010" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10100" model="150">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10150" model="50">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10101" model="151">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10151" model="51">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10102" model="152">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10152" model="52">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10103" model="153">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10153" model="53">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10104" model="154">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10154" model="54">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10105" model="155">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10155" model="55">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10106" model="156">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10156" model="56">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10107" model="157">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10157" model="57">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10108" model="158">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10158" model="58">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="102" parentId="100" text="DPF" textModel="12">
        <components>
          <label id="1020" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10200" model="160">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10250" model="60">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10201" model="161">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10251" model="61">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10202" model="162">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10252" model="62">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10203" model="163">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10253" model="63">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10204" model="164">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="340" />
              <property id="9" value="728" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10254" model="64">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="387" />
              <property id="9" value="728" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10205" model="165">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10255" model="65">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10206" model="166">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10256" model="66">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10207" model="167">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10257" model="67">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="103" parentId="100" text="Turbo" textModel="13">
        <components>
          <label id="1030" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10300" model="170">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10350" model="70">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10301" model="171">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10351" model="71">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10302" model="172">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10352" model="72">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10303" model="173">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10353" model="73">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10304" model="174">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10354" model="74">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10305" model="175">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10355" model="75">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10306" model="176">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10356" model="76">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10307" model="177">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10357" model="77">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10308" model="178">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10358" model="78">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="104" parentId="100" text="Injection" textModel="14">
        <components>
          <label id="1040" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10400" model="180">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10450" model="80">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10401" model="181">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10451" model="81">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10402" model="182">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10452" model="82">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10403" model="183">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10453" model="83">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10404" model="184">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10454" model="84">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10405" model="185">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10455" model="85">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10406" model="186">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10456" model="86">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10407" model="187">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10457" model="87">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10408" model="188">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="340" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10458" model="88">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="387" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="105" parentId="100" text="Battery" textModel="15">
        <components>
          <label id="1050" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10500" model="190">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10550" model="90">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10501" model="191">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10551" model="91">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10502" model="192">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10552" model="92">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10503" model="193">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10553" model="93">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="106" parentId="100" text="Gearbox" textModel="16">
        <components>
          <label id="1060" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10600" model="200">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10650" model="100">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10601" model="201">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="1114" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10651" model="101">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="1114" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10602" model="202">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="340" />
              <property id="9" value="1114" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10652" model="102">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="387" />
              <property id="9" value="1114" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="107" parentId="100" text="Faults" textModel="17">
        <components>
          <label id="1070" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <label id="10700" model="210">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="1114" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10750" model="110">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="1114" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10701" model="211">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="208" />
              <property id="9" value="1114" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10751" model="111">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="255" />
              <property id="9" value="1114" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="108" parentId="100" text="DPF scheme" textModel="18">
        <components>
          <label id="1080" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <image id="10870" model="400">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="428" />
              <property id="9" value="560" />
              <property id="10" value="32" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10877" model="407">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="70" />
              <property id="9" value="560" />
              <property id="10" value="352" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <label id="10800" model="220">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="76" />
              <property id="9" value="300" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10850" model="120">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="123" />
              <property id="9" value="300" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10801" model="221">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="340" />
              <property id="9" value="518" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10851" model="121">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="387" />
              <property id="9" value="518" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10802" model="222">
            <properties>
              <property id="20" value="960" />
              <property id="21" value="76" />
              <property id="9" value="300" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10852" model="122">
            <properties>
              <property id="20" value="960" />
              <property id="21" value="123" />
              <property id="9" value="300" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10803" model="223">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="208" />
              <property id="9" value="300" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10853" model="123">
            <properties>
              <property id="20" value="650" />
              <property id="21" value="255" />
              <property id="9" value="300" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10804" model="224">
            <properties>
              <property id="20" value="960" />
              <property id="21" value="208" />
              <property id="9" value="300" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10854" model="124">
            <properties>
              <property id="20" value="960" />
              <property id="21" value="255" />
              <property id="9" value="300" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="109" parentId="100" text="Injectors" textModel="19">
        <components>
          <label id="1090" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <image id="10971" model="401">
            <properties>
              <property id="20" value="154" />
              <property id="21" value="330" />
              <property id="9" value="175" />
              <property id="10" value="30" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10972" model="402">
            <properties>
              <property id="20" value="434" />
              <property id="21" value="330" />
              <property id="9" value="175" />
              <property id="10" value="30" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10973" model="403">
            <properties>
              <property id="20" value="714" />
              <property id="21" value="330" />
              <property id="9" value="175" />
              <property id="10" value="30" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10974" model="404">
            <properties>
              <property id="20" value="994" />
              <property id="21" value="330" />
              <property id="9" value="175" />
              <property id="10" value="30" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10976" model="406">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="190" />
              <property id="9" value="96" />
              <property id="10" value="250" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10978" model="408">
            <properties>
              <property id="20" value="334" />
              <property id="21" value="190" />
              <property id="9" value="96" />
              <property id="10" value="250" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10979" model="409">
            <properties>
              <property id="20" value="614" />
              <property id="21" value="190" />
              <property id="9" value="96" />
              <property id="10" value="250" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <image id="10980" model="410">
            <properties>
              <property id="20" value="894" />
              <property id="21" value="190" />
              <property id="9" value="96" />
              <property id="10" value="250" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <label id="10900" model="230">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10950" model="130">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10901" model="231">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10951" model="131">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10902" model="232">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10952" model="132">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10903" model="233">
            <properties>
              <property id="20" value="154" />
              <property id="21" value="196" />
              <property id="9" value="175" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10953" model="133">
            <properties>
              <property id="20" value="154" />
              <property id="21" value="243" />
              <property id="9" value="175" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10904" model="234">
            <properties>
              <property id="20" value="434" />
              <property id="21" value="196" />
              <property id="9" value="175" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10954" model="134">
            <properties>
              <property id="20" value="434" />
              <property id="21" value="243" />
              <property id="9" value="175" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10905" model="235">
            <properties>
              <property id="20" value="714" />
              <property id="21" value="196" />
              <property id="9" value="175" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10955" model="135">
            <properties>
              <property id="20" value="714" />
              <property id="21" value="243" />
              <property id="9" value="175" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="10906" model="236">
            <properties>
              <property id="20" value="994" />
              <property id="21" value="196" />
              <property id="9" value="175" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="10956" model="136">
            <properties>
              <property id="20" value="994" />
              <property id="21" value="243" />
              <property id="9" value="175" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
      <hmiState id="110" parentId="100" text="Battery scheme" textModel="20">
        <components>
          <label id="1100" model="49">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="18" />
              <property id="9" value="1114" />
              <property id="10" value="40" />
            </properties>
          </label>
          <image id="11075" model="405">
            <properties>
              <property id="20" value="54" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="360" />
              <property id="2" value="false" />
              <property id="3" value="true" />
            </properties>
          </image>
          <label id="11000" model="240">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="11050" model="140">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="11001" model="241">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="76" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="11051" model="141">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="123" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="11002" model="242">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="11052" model="142">
            <properties>
              <property id="20" value="440" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
          <label id="11003" model="243">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="208" />
              <property id="9" value="342" />
              <property id="10" value="45" />
            </properties>
          </label>
          <label id="11053" model="143">
            <properties>
              <property id="20" value="826" />
              <property id="21" value="255" />
              <property id="9" value="342" />
              <property id="10" value="60" />
            </properties>
          </label>
        </components>
      </hmiState>
    </hmiStates>
  </pluginApp>
</pluginApps>
KT_FILE_END
chmod 755 kombitext.sh boot.sh
echo "текстовите файлове: готово"
