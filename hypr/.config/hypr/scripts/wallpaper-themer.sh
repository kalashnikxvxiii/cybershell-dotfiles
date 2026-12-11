#!/bin/bash

WALLPAPER_DIR="$HOME/Pictures/wallpapers"
WPE_DIR="$HOME/.config/steamcmd-isolated/.steam/SteamApps/workshop/content/431960"
WALLUST=$(command -v wallust 2>/dev/null || echo "$HOME/.local/share/cargo/bin/wallust")
STATE_DIR="$HOME/.cache/wallpaper-themer"
AUTO_INTERVAL=300
DAEMON_PID_FILE="$STATE_DIR/daemon.pid"
AUDIO_VOLUME_FILE="$STATE_DIR/audio_volume"
AUDIO_LAST_VOL_FILE="$STATE_DIR/audio_last_volume"
FULLSCREEN_WHITELIST=("discord" "kitty" "foot" "alacritty")
WPE_SETTINGS_DIR="$HOME/.config/quickshell/wpe-settings"

mkdir -p "$STATE_DIR"

# ---------------------------------------------------------------------------
# Pool management
# ---------------------------------------------------------------------------

get_pool() {
    cat "$STATE_DIR/pool" 2>/dev/null || echo "static"
}

toggle_pool() {
    local current
    current=$(get_pool)
    case "$current" in
        static) echo "wpe" > "$STATE_DIR/pool";   notify-send "Wallpaper" "Pool: Wallpaper Engine" ;;
        wpe)    echo "mixed" > "$STATE_DIR/pool";  notify-send "Wallpaper" "Pool: misto — statici + WPE" ;;
        mixed)  echo "static" > "$STATE_DIR/pool"; notify-send "Wallpaper" "Pool: statici" ;;
    esac
}

# ---------------------------------------------------------------------------
# Wallpaper sources
# ---------------------------------------------------------------------------

get_static_wallpapers() {
    find "$WALLPAPER_DIR" -maxdepth 1 -type f \
        \( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" \
            -o -iname "*.gif" -o -iname "*.webp" \)
}

get_wpe_wallpapers() {
    find "$WPE_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null
}

get_wallpapers() {
    local pool
    pool=$(get_pool)
    case "$pool" in
        static) get_static_wallpapers ;;
        wpe)    get_wpe_wallpapers ;;
        mixed)  get_static_wallpapers; get_wpe_wallpapers ;;
    esac
}

is_wpe() {
    local entry="$1"
    [ -d "$entry" ] && [ -f "$entry/project.json" ]
}

get_wpe_id() {
    basename "$1"
}

get_wp_title() {
    local entry="$1"
    if is_wpe "$entry"; then
        jq -r '.title // ""' "$entry/project.json" 2>/dev/null
    else
        basename "$entry"
    fi
}

get_wpe_type() {
    local entry="$1"
    jq -r '.type // "scene"' "$entry/project.json" 2>/dev/null || echo "scene"
}

get_wpe_preview() {
    local entry="$1"
    if [ -f "$entry/preview.jpg" ]; then
        echo "$entry/preview.jpg"
    else
        find "$entry" -name "preview.*" -type f 2>/dev/null | head -1
    fi
}

# ---------------------------------------------------------------------------
# WPE process management
# ---------------------------------------------------------------------------

# Waits until no engine is left on the screen. A fixed sleep is not enough:
# a scene with mpv takes longer than that to shut down, and whoever launches
# next finds it still alive -- two engines on one screen.
wait_wpe_gone() {
    local screen="$1" i
    for i in $(seq 1 40); do
        pgrep -f "linux-wallpaperengine.*--screen-root ${screen}" >/dev/null 2>&1 || return 0
        sleep 0.1
    done
    return 1
}

kill_wpe_on_screen() {
    local screen="$1"
    local pid_file="$STATE_DIR/pid_${screen}"
    # Kill il PID tracciato
    if [ -f "$pid_file" ]; then
        local pid
        pid=$(cat "$pid_file" 2>/dev/null)
        [ -n "$pid" ] && kill "$pid" 2>/dev/null
        rm -f "$pid_file"
    fi
    # Kill tutti i WPE orfani sullo stesso screen
    pkill -f "linux-wallpaperengine.*--screen-root $screen" 2>/dev/null
    wait_wpe_gone "$screen"
    # The preview bookkeeping goes too: the process is dead, but its pid file
    # used to survive this function and point at nothing.
    rm -f "/tmp/qs-wpe-preview-pid-${screen}"
}

start_wpe_on_screen() {
    local screen="$1"
    local entry="$2"
    local wpe_id
    wpe_id=$(get_wpe_id "$entry")

    kill_wpe_on_screen "$screen"

    local wpe_args=(
        --screen-root "$screen"
        --bg "$wpe_id"
        --volume 100
        --noautomute
        --no-fullscreen-pause
    )
    local app
    for app in "${FULLSCREEN_WHITELIST[@]}"; do
        wpe_args+=(--fullscreen-pause-ignore-appid "$app")
    done

    # Per-wallpaper flags and --set-property overrides from the picker, one argument per line
    local extra=()
    [ -f "$WPE_SETTINGS_DIR/$wpe_id.args" ] && mapfile -t extra < "$WPE_SETTINGS_DIR/$wpe_id.args"
    wpe_args+=("${extra[@]}")

    pgrep -f "linux-wallpaperengine.*--screen-root ${screen}" >/dev/null 2>&1 && \
        { echo "$(date '+%d/%m %T') DOUBLE on $screen from ${FUNCNAME[0]}" \
            >> "$STATE_DIR/wpe-double.log"
          notify-send -u critical "WPE" "Two engines on $screen (${FUNCNAME[0]})"; } 
    linux-wallpaperengine "${wpe_args[@]}" > "$STATE_DIR/wpe_${screen}.log" 2>&1 &
    local new_pid=$!
    disown $new_pid
    echo "$new_pid" > "$STATE_DIR/pid_${screen}"
    sleep 0.4
    if ! kill -0 "$new_pid" 2>/dev/null; then
        rm -f "$STATE_DIR/pid_${screen}"
        notify-send -u critical "Wallpaper Engine" \
            "Avvio fallito su $screen - $STATE_DIR/wpe_${screen}.log"
        return 1
    fi
}

start_wpe_direct() {
    local screen="$1"
    local entry="$2"
    local wpe_id
    wpe_id=$(get_wpe_id "$entry")

    local wpe_args=(
        --screen-root "$screen"
        --bg "$wpe_id"
        --volume 100
        --noautomute
        --no-fullscreen-pause
    )
    local app
    for app in "${FULLSCREEN_WHITELIST[@]}"; do
        wpe_args+=(--fullscreen-pause-ignore-appid "$app")
    done

    # Per-wallpaper flags and --set-property overrides from the picker, one argument per line
    local extra=()
    [ -f "$WPE_SETTINGS_DIR/$wpe_id.args" ] && mapfile -t extra < "$WPE_SETTINGS_DIR/$wpe_id.args"
    wpe_args+=("${extra[@]}")

    pgrep -f "linux-wallpaperengine.*--screen-root ${screen}" >/dev/null 2>&1 && \
        { echo "$(date '+%d/%m %T') DOUBLE on $screen from ${FUNCNAME[0]}" \
            >> "$STATE_DIR/wpe-double.log"
          notify-send -u critical "WPE" "Two engines on $screen (${FUNCNAME[0]})"; } 
    linux-wallpaperengine "${wpe_args[@]}" > "$STATE_DIR/wpe_${screen}.log" 2>&1 &
    local new_pid=$!
    disown $new_pid
    echo "$new_pid" > "$STATE_DIR/pid_${screen}"
    sleep 0.4
    if ! kill -0 "$new_pid" 2>/dev/null; then
        rm -f "$STATE_DIR/pid_${screen}"
        notify-send -u critical "Wallpaper Engine" \
            "Avvio fallito su $screen - $STATE_DIR/wpe_${screen}.log"
        return 1
    fi
    apply_audio_for_screen_async "$screen" "$entry" "$new_pid" "$(get_audio_volume)"
}

is_wpe_running_on_screen() {
    local screen="$1"
    local pid_file; pid_file=$(get_wpe_pid_file "$screen")
    [ -n "$pid_file" ] || return 1
    local pid
    pid=$(cat "$pid_file" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

# ---------------------------------------------------------------------------
# PipeWire audio control
# ---------------------------------------------------------------------------

get_audio_volume() {
    cat "$AUDIO_VOLUME_FILE" 2>/dev/null || echo "0"
}

# The pid file whose process is actually alive, preview first -- that is what
# is on screen. Testing existence alone is not enough: a preview kills the
# themer's engine without clearing its file, so that file would shadow the
# live one while pointing at a dead process.
get_wpe_pid_file() {
    local screen="$1" f p
    for f in "/tmp/qs-wpe-preview-pid-${screen}" "$STATE_DIR/pid_${screen}"; do
        [ -f "$f" ] || continue
        p=$(cat "$f" 2>/dev/null)
        [ -n "$p" ] && kill -0 "$p" 2>/dev/null && { echo "$f"; return; }
    done
}

get_pw_clients_for_pid() {
    local target_pid="$1"
    pw-cli ls Client 2>/dev/null | awk -v pid="$target_pid" '
        /object.serial/ { serial = $NF; gsub(/"/, "", serial) }
        /pipewire.sec.pid/ {
            p = $NF; gsub(/"/, "", p)
            if (p == pid) print serial
        }
    '
}

get_inputs_for_clients() {
    local clients_str="$1"
    [ -z "$clients_str" ] && return
    pactl list sink-inputs 2>/dev/null | awk -v clients="$clients_str" '
        BEGIN { n = split(clients, ca); for (i=1; i<=n; i++) cset[ca[i]] = 1 }
        /^Sink Input #/ {
            if (cur_id != "" && cur_client in cset) print cur_id
            cur_id = substr($3, 2); cur_client = ""
        }
        /Client:/ { if ($1 == "Client:") cur_client = $2 }
        END { if (cur_id != "" && cur_client in cset) print cur_id }
    '
}

get_inputs_for_pid() {
    local pid="$1"
    local clients
    clients=$(get_pw_clients_for_pid "$pid" | tr '\n' ' ')
    [ -n "$clients" ] && get_inputs_for_clients "$clients"
}

get_wpe_inputs_for_screen() {
    local screen="$1"
    local pid_file; pid_file=$(get_wpe_pid_file "$screen")
    [ -n "$pid_file" ] || return
    local wpe_pid
    wpe_pid=$(cat "$pid_file" 2>/dev/null) || return

    local all_inputs=""
    all_inputs+=$(get_inputs_for_pid "$wpe_pid")$'\n'

    # Video wallpapers: mpv child process
    local wpe_id
    wpe_id=$(tr '\0' ' ' < "/proc/${wpe_pid}/cmdline" 2>/dev/null \
            | sed -n 's/.*--bg \([0-9][0-9]*\).*/\1/p')
    if [ -n "$wpe_id" ]; then
        local mpv_pid
        while IFS= read -r mpv_pid; do
            all_inputs+=$(get_inputs_for_pid "$mpv_pid")$'\n'
        done < <(pgrep -f "$WPE_DIR/$wpe_id" 2>/dev/null)
    fi


    echo "$all_inputs" | grep -v '^$' | sort -u
}

apply_audio_for_screen_async() {
    local screen="$1"
    local entry="$2"
    local wpe_pid="$3"
    local vol="$4"
    local wpe_type
    wpe_type=$(get_wpe_type "$entry")
    local wpe_id
    wpe_id=$(get_wpe_id "$entry")

    (
        local attempt all_clients clients mpv_pid inputs
        for attempt in $(seq 1 50); do
            all_clients=""
            clients=$(get_pw_clients_for_pid "$wpe_pid" | tr '\n' ' ')
            [ -n "$clients" ] && all_clients+="$clients "

            if [ "$wpe_type" = "video" ]; then
                while IFS= read -r mpv_pid; do
                    clients=$(get_pw_clients_for_pid "$mpv_pid" | tr '\n' ' ')
                    [ -n "$clients" ] && all_clients+="$clients "
                done < <(pgrep -f "$WPE_DIR/$wpe_id" 2>/dev/null)
            fi

            if [ -n "$all_clients" ]; then
                inputs=$(get_inputs_for_clients "$all_clients")
                if [ -n "$(echo "$inputs" | tr -d '[:space:]')" ]; then
                    while IFS= read -r sid; do
                        [ -n "$sid" ] && pactl set-sink-input-volume "$sid" "${vol}%"
                    done <<< "$inputs"
                    return
                fi
            fi
            sleep 0.1
        done
    ) &
}

pick_random_wp() {
    local exclude="${1:-}"
    local wps=()
    mapfile -t wps < <(get_wallpapers)
    local count=${#wps[@]}
    [ "$count" -eq 0 ] && return 1
    local wp attempts=0
    while true; do
        wp="${wps[$((RANDOM % count))]}"
        [ -n "$wp" ] && { [ -z "$exclude" ] || [ "$wp" != "$exclude" ]; } && break
        attempts=$((attempts + 1))
        [ $attempts -gt 20 ] && break
    done
    echo "$wp"
}

get_order() {
    cat "$STATE_DIR/order" 2>/dev/null || echo "random"
}

toggle_order() {
    if [ "$(get_order)" = "random" ]; then
        echo "alpha" > "$STATE_DIR/order"
        notify-send "Wallpaper" "Ordine: alfabetico"
    else
        echo "random" > "$STATE_DIR/order"
        notify-send "Wallpaper" "Ordine: casuale"
    fi
}

_sorted_wps() {
    local entry
    while IFS= read -r entry; do
        local title
        title=$(get_wp_title "$entry")
        [ -z "$title" ] && title="$entry"
        printf '%s\t%s\n' "$title" "$entry"
    done < <(get_wallpapers) | sort -f | cut -f2
}

pick_next_wp() {
    local exclude="${1:-}"
    if [ "$(get_order)" = "random" ]; then
        pick_random_wp "$exclude"
        return
    fi
    local sorted=()
    mapfile -t sorted < <(_sorted_wps)
    local count=${#sorted[@]}
    [ "$count" -eq 0 ] && return 1
    local pos=0
    if [ -n "$exclude" ]; then
        for i in "${!sorted[@]}"; do
            if [ "${sorted[$i]}" = "$exclude" ]; then
                pos=$(( (i + 1) % count ))
                break
            fi
        done
    fi
    echo "${sorted[$pos]}"
}

save_state() {
    echo "$2" > "$STATE_DIR/current_${1}"
    date +%s > "$STATE_DIR/start_time_${1}"
}

get_current_wp() {
    cat "$STATE_DIR/current_${1}" 2>/dev/null || echo ""
}

# ---------------------------------------------------------------------------
# awww helpers
# ---------------------------------------------------------------------------

wait_for_awww() {
    awww wait 2>/dev/null || true
}

# Read transition config from QS's transitions.json and emit --transition-*
# flags for `awww img`. Without this, awww-daemon uses its compile-time
# default ("simple") and ignores whatever the user picked in
# TransitionEditor.qml — the env vars are also not propagated because the
# daemon was spawned by Hyprland at session start, way before QS exists.
_transition_flags() {
    local cfg="$HOME/.config/quickshell/transitions.json"
    [ -f "$cfg" ] || return
    command -v jq >/dev/null 2>&1 || return
    jq -r '
        def opt(key; flag):
            if has(key) and (.[key] | tostring) != "" and (.[key] | tostring) != "null"
            then "\(flag)=\(.[key])" else empty end;
        if (.type // "" | tostring) == "random-all" then "--transition-type=random"
        elif (.type // "" | tostring | startswith("skwd:")) then "--transition-type=fade"
        else opt("type"; "--transition-type") end,
        opt("duration"; "--transition-duration"),
        opt("fps";      "--transition-fps"),
        opt("step";     "--transition-step"),
        opt("angle";    "--transition-angle"),
        opt("pos";      "--transition-pos"),
        opt("bezier";   "--transition-bezier"),
        opt("wave";     "--transition-wave")
    ' "$cfg" 2>/dev/null
}

# ---------------------------------------------------------------------------
# skwd-paper transitions ("skwd:<effect>" types in transitions.json)
# ---------------------------------------------------------------------------
# skwd-wall-vk sits on top of awww only while the effect runs: it shows the
# current frame and holds, we release it, awww switches to the target
# underneath halfway through, and vk exits by itself once the effect ends.
# skwd-paper-v2 is not used: its still renderer flashes the target first.

_skwd_effect() {
    local cfg="$HOME/.config/quickshell/transitions.json"
    [ -f "$cfg" ] || return
    local effect
    effect=$(jq -r '(.type // "") | if . == "random-all" then .
        elif startswith("skwd:") then ltrimstr("skwd:") else empty end' "$cfg" 2>/dev/null)
    # random-all: coin flip between the two families, each picks its own.
    # SRANDOM, not RANDOM: RANDOM repeats inside $(...) subshells
    if [ "$effect" = "random-all" ]; then
        (( SRANDOM % 2 )) && effect="random" || effect=""
    fi
    echo "$effect"
}

_skwd_duration_ms() {
    jq -r '[50, ((.duration // 1.5) * 1000 | floor), 10000] | sort | .[1]' \
        "$HOME/.config/quickshell/transitions.json" 2>/dev/null || echo 1500
}

# Returns 1 when the effect could not start; the caller falls back to awww.
skwd_transition() {
    local screen="$1" img="$2" effect="$3"
    command -v skwd-wall-vk >/dev/null 2>&1 || return 1

    local cur
    cur=$(awww query 2>/dev/null | grep "^: $screen:" | sed 's/.*image: //')
    [ -f "$cur" ] && [ "$cur" != "$img" ] || return 1
    # The overlay path is only verified on still images
    [[ "$cur" == *.gif || "$img" == *.gif ]] && return 1

    local pidfile="${XDG_RUNTIME_DIR:-/tmp}/qs-skwd-vk-${screen}"
    local old
    old=$(cat "$pidfile" 2>/dev/null)
    [ -n "$old" ] && kill "$old" 2>/dev/null

    local dur dir vk ctl i
    dur=$(_skwd_duration_ms)
    dir=$(mktemp -d) || return 1
    mkfifo "$dir/ctl" || { rm -rf "$dir"; return 1; }
    skwd-wall-vk "$screen" "$img" --transition-from "$cur" --shader "$effect" \
        --duration-ms "$dur" --transition-hold --fill-mode fill --mute true \
        --layer background <"$dir/ctl" >"$dir/log" 2>&1 &
    vk=$!
    # vk quits when its stdin closes: this fd stays open until it is done
    exec {ctl}>"$dir/ctl"

    # Ready = the current frame is on screen and the effect is on hold
    for ((i = 0; i < 150; i++)); do
        grep -q "paper.ready" "$dir/log" && break
        kill -0 "$vk" 2>/dev/null || break
        sleep 0.02
    done
    if ! grep -q "paper.ready" "$dir/log"; then
        exec {ctl}>&-
        kill "$vk" 2>/dev/null
        rm -rf "$dir"
        return 1
    fi

    echo "$vk" > "$pidfile"
    echo '{"to":"","pause":false}' >&"$ctl"
    (
        sleep "$(awk -v d="$dur" 'BEGIN { print d / 2000 }')"
        # A newer apply took this screen over: awww is its business now
        [ "$(cat "$pidfile" 2>/dev/null)" = "$vk" ] \
            && awww img "$img" --outputs "$screen" --transition-type none
        for ((i = 0; i < (dur + 3000) / 50; i++)); do
            kill -0 "$vk" 2>/dev/null || break
            sleep 0.05
        done
        kill "$vk" 2>/dev/null
        [ "$(cat "$pidfile" 2>/dev/null)" = "$vk" ] && rm -f "$pidfile"
        rm -rf "$dir"
    ) >/dev/null 2>&1 &
    exec {ctl}>&-
    return 0
}

awww_transition() {
    local screen="$1"
    local img="$2"
    local final_img
    final_img=$(make_blur_composite "$screen" "$img")
    local effect
    effect=$(_skwd_effect)
    [ -n "$effect" ] && skwd_transition "$screen" "$final_img" "$effect" && return
    local flags=()
    while IFS= read -r f; do
        [ -n "$f" ] && flags+=("$f")
    done < <(_transition_flags)
    awww img "$final_img" --outputs "$screen" "${flags[@]}"
}

# Helper: generate a composite image (blurred backdrop + foreground fit)
make_blur_composite() {
    local screen="$1"
    local img="$2"

    local res
    res=$(hyprctl monitors -j 2>/dev/null \
        | jq -r --arg s "$screen" '.[] | select(.name==$s) | "\(.width)x\(.height)"')
    [ -z "$res" ] && { echo "$img"; return; }

    local mime
    mime=$(file -b --mime-type "$img" 2>/dev/null)

    local key
    key=$(printf '%s|%s' "$img" "$res" | sha1sum | awk '{print $1}')

    local screen_w=${res%x*}
    local screen_h=${res#*x}
    local small_w=480
    local small_h=$((screen_h * small_w / screen_w))
    local small="${small_w}x${small_h}"

    # GIF animati: composite animato (backdrop statico blurrato + GIF fit foreground)
    if [ "$mime" = "image/gif" ]; then
        local out="/tmp/qs-wp-${screen}-${key}.gif"
        [ -f "$out" ] && { echo "$out"; return; }

        ls -t /tmp/qs-wp-${screen}-*.jpg /tmp/qs-wp-${screen}-*.gif 2>/dev/null | tail -n +6 | xargs -r rm -f

        local backdrop
        backdrop=$(mktemp /tmp/qs-wp-bg-XXXXXX.png)

        # Backdrop statico dal primo frame
        magick "${img}[0]" \
            -thumbnail "${small}^" -gravity center -extent "$small" \
            -blur 0x12 -modulate 85,75,100 \
            -resize "${res}!" \
            "$backdrop" 2>/dev/null

        # Composite ogni frame del GIF sul backdrop
        if magick "$backdrop" null: \
            \( "$img" -coalesce -resize "${res}" \) \
            -gravity center -compose over -layers composite \
            -layers optimize \
            "$out" 2>/dev/null; then
            rm -f "$backdrop"
            echo "$out"
        else
            rm -f "$backdrop"
            echo "$img"
        fi
        return
    fi

    # Static image: logica esistente
    local out="/tmp/qs-wp-${screen}-${key}.jpg"
    [ -f "$out" ] && { echo "$out"; return; }

    ls -t /tmp/qs-wp-${screen}-*.jpg /tmp/qs-wp-${screen}-*.gif 2>/dev/null | tail -n +6 | xargs -r rm -f

    if magick "$img" \
        \( -clone 0 -thumbnail "${small}^" -gravity center -extent "$small" \
           -blur 0x12 -modulate 85,75,100 \
           -resize "${res}!" \) \
        \( -clone 0 -resize "${res}" \) \
        -delete 0 \
        -gravity center -compose over -composite \
        -quality 88 "$out" 2>/dev/null; then
        echo "$out"
    else
        echo "$img"
    fi
}

# ---------------------------------------------------------------------------
# Color theming
# ---------------------------------------------------------------------------

apply_colors() {
    local dp1_wp
    dp1_wp=$(get_current_wp "DP-1")
    [ -z "$dp1_wp" ] && return

    local color_source
    if is_wpe "$dp1_wp"; then
        color_source=$(get_wpe_preview "$dp1_wp")
    else
        color_source="$dp1_wp"
    fi

    # `--skip-sequences` is the actual fix: without it wallust writes OSC
    # escape sequences to its stdio and waits for the terminal's reply.
    # In a daemon context (Quickshell.execDetached → bash → wallust) there
    # is no real TTY, so wallust blocks indefinitely on `Setting terminal
    # colors`, the parent stays in `wait`, `change.lock` is never released,
    # and the rotation freezes. Templates are still generated, so kitty/
    # swaync/etc. get the new palette as before.
    # `setsid` + closed stdio + timeout 20 are belt-and-suspenders against
    # any future stall.
    [ -n "$color_source" ] && [ -f "$color_source" ] \
        && timeout 20 setsid "$WALLUST" run --skip-sequences "$color_source" \
            </dev/null >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Wallpaper change
# ---------------------------------------------------------------------------

_wpe_health_check() {
    local screen="$1"
    local expected_entry="$2"
    sleep 3
    # Se l'utente ha cambiato wallpaper nel frattempo, abortisci
    local current
    current=$(get_current_wp "$screen")
    [ "$current" != "$expected_entry" ] && return
    # Se il processo è ancora vivo, tutto ok
    local pid
    pid=$(cat "$(get_wpe_pid_file "$screen")" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && return
    # WPE crashato — riprova con un altro wallpaper (max 3 tentativi)
    local exclude="$expected_entry"
    local attempt
    for attempt in 1 2 3; do
        local new_entry
        new_entry=$(pick_next_wp "$exclude")
        [ -z "$new_entry" ] && return
        if is_wpe "$new_entry"; then
            save_state "$screen" "$new_entry"
            start_wpe_on_screen "$screen" "$new_entry"
            sleep 3
            # Controlla di nuovo che nessuno abbia cambiato
            current=$(get_current_wp "$screen")
            [ "$current" != "$new_entry" ] && return
            pid=$(cat "$STATE_DIR/pid_${screen}" 2>/dev/null)
            if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
                return
            fi
            exclude="$new_entry"
        else
            save_state "$screen" "$new_entry"
            kill_wpe_on_screen "$screen"
            awww_transition "$screen" "$new_entry"
            return
        fi
    done
}

start_screen() {
    local screen="$1"
    local entry="$2"

    save_state "$screen" "$entry"

    if is_wpe "$entry"; then
        start_wpe_on_screen "$screen" "$entry"

        local preview
        preview=$(get_wpe_preview "$entry")
        [ -n "$preview" ] && awww img "$(make_blur_composite "$screen" "$preview")" \
            --outputs "$screen"

        local wpe_pid
        wpe_pid=$(cat "$(get_wpe_pid_file "$screen")" 2>/dev/null)
        if [ -n "$wpe_pid" ] && kill -0 "$wpe_pid" 2>/dev/null; then
            apply_audio_for_screen_async "$screen" "$entry" "$wpe_pid" "$(get_audio_volume)"
        fi
    else
        kill_wpe_on_screen "$screen"
        awww_transition "$screen" "$entry"
    fi
}

LOCK_FILE="$STATE_DIR/change.lock"

acquire_lock() {
    if [ -f "$LOCK_FILE" ]; then
        local lock_pid
        lock_pid=$(cat "$LOCK_FILE" 2>/dev/null)
        # Stale lock (dead process)
        if [ -n "$lock_pid" ] && kill -0 "$lock_pid" 2>/dev/null; then
            return 1
        fi
    fi
    echo $$ > "$LOCK_FILE"
}

release_lock() {
    rm -f "$LOCK_FILE"
}

change_both() {
    acquire_lock || return
    trap release_lock EXIT
    local dp1_wp hdmi_wp
    dp1_wp=$(pick_next_wp "$(get_current_wp "DP-1")")
    hdmi_wp=$(pick_next_wp "$dp1_wp")

    # Update awww with the previews before killing it (avoid preview stale)
    if is_wpe "$dp1_wp"; then
        local p; p=$(get_wpe_preview "$dp1_wp")
        [ -n "$p" ] && awww img "$p" --outputs "DP-1" &
    fi
    if is_wpe "$hdmi_wp"; then
        local p; p=$(get_wpe_preview "$hdmi_wp")
        [ -n "$p" ] && awww img "$p" --outputs "HDMI-A-1" &
    fi

    # Kill ALL WPE in one-shot, then wait for every one of them to be gone.
    # This loop used to range over "$@", copied from playlist_apply -- but
    # change_both is always called without arguments, so it killed nothing and
    # the new engines were launched on top of the old ones (SUPER+W in "both"
    # mode). The screens are the two this function changes.
    local scr
    for scr in DP-1 HDMI-A-1; do
        pkill -9 -f "linux-wallpaperengine.*--screen-root $scr" 2>/dev/null
    done
    rm -f "$STATE_DIR"/pid_*
    # A real wait rather than a fixed sleep: teardown of a scene with mpv can
    # outlast it, even after SIGKILL. Killed in parallel above, so waiting in
    # turn here costs the slowest exit, not the sum of them.
    for scr in DP-1 HDMI-A-1; do
        wait_wpe_gone "$scr"
        rm -f "/tmp/qs-wpe-preview-pid-${scr}"
    done

    # Avvia entrambi
    save_state "DP-1" "$dp1_wp"
    save_state "HDMI-A-1" "$hdmi_wp"
    if is_wpe "$dp1_wp"; then
        start_wpe_direct "DP-1" "$dp1_wp"
        _wpe_health_check "DP-1" "$dp1_wp" &
    else
        awww_transition "DP-1" "$dp1_wp"
    fi
    if is_wpe "$hdmi_wp"; then
        start_wpe_direct "HDMI-A-1" "$hdmi_wp"
        _wpe_health_check "HDMI-A-1" "$hdmi_wp" &
    else
        awww_transition "HDMI-A-1" "$hdmi_wp"
    fi

    apply_colors
    local title
    title=$(get_wp_title "$dp1_wp")
    notify-send -t 2000 -i image-x-generic "Wallpaper" "$title"
    release_lock
    trap - EXIT
}

get_mode() {
    cat "$STATE_DIR/mode" 2>/dev/null || echo "both"
}

toggle_mode() {
    if [ "$(get_mode)" = "both" ]; then
        echo "cursor" > "$STATE_DIR/mode"
        notify-send "Wallpaper" "Mode: single"
    else
        echo "both" > "$STATE_DIR/mode"
        notify-send "Wallpaper" "Mode: both"
    fi
}

get_cursor_screen() {
    local cursor cx cy
    cursor=$(hyprctl cursorpos)
    cx=$(echo "$cursor" | cut -d',' -f1 | tr -d ' ')
    cy=$(echo "$cursor" | cut -d',' -f2 | tr -d ' ')
    hyprctl monitors -j | jq -r \
        ".[] | select(.x <= ($cx | tonumber) and (.x + .width) > ($cx | tonumber) and .y <= ($cy | tonumber) and (.y + .height) > ($cy | tonumber)) | .name"
}

change_cursor() {
    acquire_lock || return
    trap release_lock EXIT
    local screen
    screen=$(get_cursor_screen)
    if [ -z "$screen" ]; then
        release_lock; trap - EXIT; return
    fi
    local wp
    wp=$(pick_next_wp "$(get_current_wp "$screen")")
    start_screen "$screen" "$wp"
    [ "$screen" = "DP-1" ] && apply_colors
    local title
    title=$(get_wp_title "$wp")
    notify-send -t 2000 -i image-x-generic "Wallpaper [$screen]" "$title"
    release_lock
    trap - EXIT
}

change_smart() {
    if [ "$(get_mode)" = "cursor" ]; then
        change_cursor
    else
        change_both
    fi
}

restore() {
    wait_for_awww
    local dp1_wp hdmi_wp
    dp1_wp=$(get_current_wp "DP-1")
    hdmi_wp=$(get_current_wp "HDMI-A-1")
    # Fallback: static wallpaper if saved state is invalid
    if [ -z "$dp1_wp" ] || { ! is_wpe "$dp1_wp" && [ ! -f "$dp1_wp" ]; }; then
        dp1_wp=$(pick_random_wp)
    fi
    if [ -z "$hdmi_wp" ] || { ! is_wpe "$hdmi_wp" && [ ! -f "$hdmi_wp" ]; }; then
        hdmi_wp=$(pick_random_wp)
    fi
    start_screen "DP-1" "$dp1_wp"
    start_screen "HDMI-A-1" "$hdmi_wp"
    apply_colors
}

set_wallpaper() {
    local screen="$1" entry="$2"
    [ -z "$screen" ] || [ -z "$entry" ] && { echo "Usage: wallpaper-themer.sh set <screen> <entry>" >&2; return 1; }
    acquire_lock || return
    trap release_lock EXIT
    start_screen "$screen" "$entry"
    [ "$screen" = "DP-1" ] && apply_colors &
    release_lock
    trap - EXIT
}

restore_screen() {
    local screen="$1" entry="$2"
    [ -z "$screen" ] || [ -z "$entry" ] && {
        echo "Usage: wallpaper-themer.sh restore-screen <screen> <entry>" >&2
        return 1
    }
    # Puts a wallpaper back and tracks it as one. The picker needs this when it
    # cancels a preview: the restore used to go through preview-wpe, so the
    # wallpaper that came back stayed counted as a preview and the health check
    # believed it was dead.
    #
    # Deliberately WITHOUT apply_colors: the colours never changed during the
    # preview, so regenerating them is wasted work and a visible kitty reload.
    #
    # And deliberately WITHOUT the lock: acquire_lock fails immediately when
    # another change is in flight, and a restore that silently does nothing
    # leaves the preview on screen. preview-wpe held no lock either.
    start_screen "$screen" "$entry"
}

# ---------------------------------------------------------------------------
# Game pause: free the engines' VRAM while a game runs (gamemode.sh on/off)
# ---------------------------------------------------------------------------

# Runtime dir, not STATE_DIR: a pause must not survive the session it was made in
PAUSE_DIR="/run/user/$(id -u)/wpe-pause"
PAUSE_FLAG="$PAUSE_DIR/active"

# acquire_lock gives up at once; a pause that silently did nothing would leave
# the engines holding VRAM under the game, so wait for the change in flight.
wait_lock() {
    local i
    for i in $(seq 1 50); do
        acquire_lock && return 0
        sleep 0.1
    done
    return 1
}

wpe_pause() {
    # Flag first: a playlist tick starting after this line launches no engine
    mkdir -p "$PAUSE_DIR" && touch "$PAUSE_FLAG"
    local locked=0
    wait_lock && { locked=1; trap release_lock EXIT; }
    local f s entry preview
    for f in "$STATE_DIR"/current_*; do
        [ -f "$f" ] || continue
        s="${f##*/current_}"
        entry=$(get_current_wp "$s")
        is_wpe "$entry" || continue
        echo "$entry" > "$PAUSE_DIR/screen_${s}"
        kill_wpe_on_screen "$s"
        # Still frame instead of whatever awww held before the engine
        preview=$(get_wpe_preview "$entry")
        [ -n "$preview" ] && awww img "$preview" --outputs "$s"
    done
    [ "$locked" = 1 ] && { release_lock; trap - EXIT; }
    return 0
}

wpe_resume() {
    local locked=0
    wait_lock && { locked=1; trap release_lock EXIT; }
    rm -f "$PAUSE_FLAG"
    local f s entry
    for f in "$PAUSE_DIR"/screen_*; do
        [ -f "$f" ] || continue
        s="${f##*/screen_}"
        entry=$(cat "$f")
        rm -f "$f"
        # Wallpaper changed by hand during the game: that choice wins
        [ "$(get_current_wp "$s")" = "$entry" ] && is_wpe "$entry" || continue
        # Rewriting current_ makes ContrastScrim restack above the new engine
        save_state "$s" "$entry"
        start_wpe_direct "$s" "$entry"
    done
    [ "$locked" = 1 ] && { release_lock; trap - EXIT; }
    return 0
}

# Usage: Playlist_apply <screen1>:<path1> [<screen2>:<path2> ...]
playlist_apply() {
    [ $# -eq 0 ] && return 1

    # Game pause: a screen whose engine is paused stays frozen until wpe-resume
    if [ -f "$PAUSE_FLAG" ]; then
        local keep=() a
        for a in "$@"; do
            [ -f "$PAUSE_DIR/screen_${a%%:*}" ] || keep+=("$a")
        done
        set -- "${keep[@]}"
        [ $# -eq 0 ] && return 0
    fi

    acquire_lock || return
    trap release_lock EXIT

    local arg s p sn

    # Phase 1: kill stale WPE su tutti gli screen passati (per-screen, -f)
    for arg in "$@"; do
        sn="${arg%%:*}"
        [ -n "$sn" ] && pkill -9 -f "linux-wallpaperengine.*--screen-root $sn" 2>/dev/null
    done
    # Wait until the killed engines have actually exited. The fixed sleep lost
    # the race: the next launch found the old engine still alive, and the
    # double-engine probe caught it from start_wpe_direct.
    #
    # Only the screens being changed lose their bookkeeping. A blanket pid_*
    # removal used to wipe the file of a screen this call never touched, so
    # that screen's engine kept running while the audio controls and the
    # health check could no longer find it.
    for arg in "$@"; do
        sn="${arg%%:*}"
        [ -n "$sn" ] || continue
        wait_wpe_gone "$sn"
        rm -f "$STATE_DIR/pid_${sn}" "/tmp/qs-wpe-preview-pid-${sn}"
    done

    # Phase 2: applica ogni entry in parallelo
    local pids=()
    for arg in "$@"; do
        s="${arg%%:*}"; p="${arg#*:}"
        if [ -n "$s" ] && [ -n "$p" ]; then
            (
                save_state "$s" "$p"
                local preview
                if is_wpe "$p" && [ -f "$PAUSE_FLAG" ]; then
                    # Game running: still frame now, engine on wpe-resume
                    echo "$p" > "$PAUSE_DIR/screen_${s}"
                    preview=$(get_wpe_preview "$p")
                    [ -n "$preview" ] && awww img "$preview" --outputs "$s"
                elif is_wpe "$p"; then
                    start_wpe_direct "$s" "$p"
                    preview=$(get_wpe_preview "$p")
                    [ -n "$preview" ] && awww img "$preview" --outputs "$s"
                else
                    awww_transition "$s" "$p"
                fi
            ) &
            pids+=($!)
        fi
    done
    for pid in "${pids[@]}"; do wait "$pid"; done

    apply_colors
    release_lock
    trap - EXIT
}

adopt_wpe_preview() {
    local screen="$1"
    local entry="$2"
    # Transfer the preview PID to the themer's state
    local preview_pid_file="/tmp/qs-wpe-preview-pid-${screen}"
    local pid
    pid=$(cat "$preview_pid_file" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        echo "$pid" > "$STATE_DIR/pid_${screen}"
        save_state "$screen" "$entry"
        apply_colors
        apply_audio_for_screen_async "$screen" "$entry" "$pid" "$(get_audio_volume)" &
    else
        # Preview died, do full start
        start_screen "$screen" "$entry"
    fi
        rm -f "$preview_pid_file"
}

# ---------------------------------------------------------------------------
# Auto daemon
# ---------------------------------------------------------------------------

run_daemon() {
    while true; do
        sleep "$AUTO_INTERVAL"
        local remaining
        remaining=$(get_video_remaining "DP-1")
        if [ "$remaining" -gt 0 ]; then
            sleep "$remaining"
        fi
        change_both
    done
}

toggle_auto() {
    if [ -f "$DAEMON_PID_FILE" ]; then
        local pid
        pid=$(cat "$DAEMON_PID_FILE")
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid"
            rm -f "$DAEMON_PID_FILE"
            notify-send "Wallpaper" "Auto-change disabled"
            return
        fi
    fi
    bash "$0" daemon &
    echo $! > "$DAEMON_PID_FILE"
    notify-send "Wallpaper" "Auto-change enabled (${AUTO_INTERVAL}s)"
}

# ---------------------------------------------------------------------------
# Audio control
# ---------------------------------------------------------------------------

audio_toggle() {
    local screen
    screen=$(get_cursor_screen)
    [ -z "$screen" ] && return
    is_wpe_running_on_screen "$screen" || return
    local vol
    vol=$(get_audio_volume)
    if [ "$vol" -eq 0 ]; then
        local new_vol
        new_vol=$(cat "$AUDIO_LAST_VOL_FILE" 2>/dev/null || echo "30")
        echo "$new_vol" > "$AUDIO_VOLUME_FILE"
        while IFS= read -r sid; do
            [ -n "$sid" ] && pactl set-sink-input-volume "$sid" "${new_vol}%"
        done < <(get_wpe_inputs_for_screen "$screen")
        notify-send "Wallpaper Audio" "Volume: ${new_vol}% [$screen]"
    else
        echo "$vol" > "$AUDIO_LAST_VOL_FILE"
        echo "0" > "$AUDIO_VOLUME_FILE"
        while IFS= read -r sid; do
            [ -n "$sid" ] && pactl set-sink-input-volume "$sid" "0%"
        done < <(get_wpe_inputs_for_screen "$screen")
        notify-send "Wallpaper Audio" "Muted [$screen]"
    fi
}

audio_volume_up() {
    local screen
    screen=$(get_cursor_screen)
    [ -z "$screen" ] && return
    is_wpe_running_on_screen "$screen" || return
    local vol
    vol=$(get_audio_volume)
    [ "$vol" -eq 0 ] && vol=$(cat "$AUDIO_LAST_VOL_FILE" 2>/dev/null || echo "20")
    vol=$((vol + 10))
    [ "$vol" -gt 100 ] && vol=100
    echo "$vol" > "$AUDIO_VOLUME_FILE"
    echo "$vol" > "$AUDIO_LAST_VOL_FILE"
    while IFS= read -r sid; do
        [ -n "$sid" ] && pactl set-sink-input-volume "$sid" "${vol}%"
    done < <(get_wpe_inputs_for_screen "$screen")
    notify-send "Wallpaper Audio" "Volume: ${vol}% [$screen]"
}

audio_volume_down() {
    local screen
    screen=$(get_cursor_screen)
    [ -z "$screen" ] && return
    is_wpe_running_on_screen "$screen" || return
    local vol
    vol=$(get_audio_volume)
    vol=$((vol - 10))
    [ "$vol" -lt 0 ] && vol=0
    echo "$vol" > "$AUDIO_VOLUME_FILE"
    if [ "$vol" -gt 0 ]; then
        echo "$vol" > "$AUDIO_LAST_VOL_FILE"
        notify-send "Wallpaper Audio" "Volume: ${vol}% [$screen]"
    else
        notify-send "Wallpaper Audio" "Muted [$screen]"
    fi
    while IFS= read -r sid; do
        [ -n "$sid" ] && pactl set-sink-input-volume "$sid" "${vol}%"
    done < <(get_wpe_inputs_for_screen "$screen")
}

# ---------------------------------------------------------------------------
# Video duration tracking
# ---------------------------------------------------------------------------

get_video_duration() {
    local entry="$1"
    is_wpe "$entry" || { echo "0"; return; }
    [ "$(get_wpe_type "$entry")" = "video" ] || { echo "0"; return; }
    local file
    file=$(jq -r '.file // ""' "$entry/project.json" 2>/dev/null)
    local video_path="$entry/$file"
    if [ -n "$file" ] && [ -f "$video_path" ]; then
        ffprobe -v quiet -print_format json -show_format "$video_path" 2>/dev/null \
            | jq '.format.duration | tonumber | ceil' 2>/dev/null || echo "0"
    else
        echo "0"
    fi
}

get_video_remaining() {
    local screen="$1"
    local entry
    entry=$(get_current_wp "$screen")
    [ -z "$entry" ] && { echo "0"; return; }
    local duration
    duration=$(get_video_duration "$entry")
    if ! [[ "$duration" =~ ^[0-9]+$ ]] || [ "$duration" -le 0 ]; then
        echo "0"; return
    fi
    local start_time now elapsed remaining
    start_time=$(cat "$STATE_DIR/start_time_${screen}" 2>/dev/null || echo "0")
    now=$(date +%s)
    elapsed=$(( (now - start_time) % duration ))
    remaining=$((duration - elapsed))
    [ "$remaining" -le 3 ] && echo "0" || echo "$remaining"
}

# ---------------------------------------------------------------------------

# Dispatch only when run as a command. When the file is sourced -- to reuse its
# functions in a test, say -- the default below would otherwise run `restore`:
# every screen's engine killed and relaunched, and the wallust palette
# regenerated, as a side effect of merely loading it.
[[ "${BASH_SOURCE[0]}" != "$0" ]] && return 0

case "${1:-restore}" in
    restore)        restore ;;
    smart)          change_smart ;;
    both)           change_both ;;
    cursor)         change_cursor ;;
    toggle-mode)    toggle_mode ;;
    toggle-order)   toggle_order ;;
    toggle-auto)    toggle_auto ;;
    toggle-pool)    toggle_pool ;;
    daemon)         run_daemon ;;
    audio-toggle)   audio_toggle ;;
    audio-up)       audio_volume_up ;;
    audio-down)     audio_volume_down ;;
    set)            set_wallpaper "$2" "$3" ;;
    restore-screen) restore_screen "$2" "$3" ;;
    adopt-wpe)      adopt_wpe_preview "$2" "$3" ;;
    playlist-apply) shift; playlist_apply "$@" ;;
    wpe-pause)      wpe_pause ;;
    wpe-resume)     wpe_resume ;;
    preview-audio)  apply_audio_for_screen_async "$2" "$3" "$4" "$(get_audio_volume)" ;;
    *)              change_smart ;;
esac
