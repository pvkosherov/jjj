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
#     clear                            маха каквото е останало в километража
#     log                              последните съобщения на start
#     autostart on [coolant,intake,volt]  engine сам при всяко пускане на мултимедията (ред в /bin/start_screen.sh)
#     autostart off                    маха реда от /bin/start_screen.sh
#     autostart                        включен ли е; лог на автоматичния старт
#     uninstall                        спира и изтрива всичко (и автоматичния старт)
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
MARK='kombitext boot hook'
HOOK="[ -f $DD/boot.sh ] && /bin/ksh $DD/boot.sh > /dev/null 2>&1 &   # $MARK"

if [ "$1" = install ]; then
    SRC=${0%/*}
    [ "$SRC" = "$0" ] && SRC=.
    case "$(uname -n)" in
        hu-jacinto*) T=/net/hu-omap$D ;;
        *) T=$D ;;
    esac
    mkdir -p "$T" || { echo "Не мога да създам $T"; exit 1; }
    [ "$(cd "$SRC" && pwd)" = "$(cd "$T" && pwd)" ] && SAME=1 || SAME=
    for f in libkombitext.so kombitext.sh boot.sh; do
        [ -n "$SAME" ] && continue
        [ "$f" = boot.sh ] && [ ! -f "$SRC/$f" ] && continue
        cp "$SRC/$f" "$T/$f" || { echo "Не мога да копирам $f"; exit 1; }
        a=$(ls -l "$SRC/$f" | awk '{print $5}'); b=$(ls -l "$T/$f" | awk '{print $5}')
        [ "$a" = "$b" ] || { echo "Размерът на $f не съвпада ($a / $b)"; exit 1; }
    done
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

case "$1" in
    running)
        is_running ;;
    autostart)
        case "$2" in
            on)
                items=${3:-coolant,intake,volt}
                echo "$items" > "$D/autostart" || exit 1
                hook_on || { rm -f "$D/autostart"; exit 1; }
                echo "Автоматичен старт: engine $items при всяко пускане на мултимедията. Изключване: autostart off"
                # пазачът и сега (ако вече върви, новият излиза сам); stop от преди се зачита
                ( trap '' HUP; KT_BOOT_DELAY=0 KT_BOOT_KEEP_PAUSE=1 ${KT_TEST_KSH:-/bin/ksh} "$D/boot.sh" < /dev/null > /dev/null 2>&1 & )
                sleep 3
                cat "$BLOG" 2> /dev/null ;;
            off)
                rm -f "$D/autostart"
                hook_off || exit 1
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
    uninstall)
        rm -f "$D/autostart"
        hook_off || { echo "Не изтривам нищо, докато редът е в $SS"; exit 1; }
        rm -f "$FILE" "$RUN"; sleep 3
        rm -rf "$D" "$LOG" "$PAUSE" "$BLOG" "$PIDF"
        echo "Изтрито" ;;
    *)
        sed -n '2,23p' "$0" ;;
esac
