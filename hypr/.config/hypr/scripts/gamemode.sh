#!/usr/bin/env bash
# gamemode.sh [on|off] — toggle effetti compositor per gaming (senza argomento: toggle)
source "$(dirname "$0")/hyprctl-lua-compat.sh"
THEMER="$(dirname "$0")/wallpaper-themer.sh"
PRIVATE="$HOME/.config/hypr/gamemode-private.sh"

# gamemoded outlives Hyprland restarts and keeps the old signature in its env
export HYPRLAND_INSTANCE_SIGNATURE="$(ls -t "/run/user/$(id -u)/hypr" | head -1)"

# In Lua mode `getoption animations:enabled` ritorna `bool: true/false`
# (in HyprLang era `int: 1/0`). Confronto con "true" per gestire entrambi.
GAMEMODE=$(hyprctl getoption animations:enabled | awk 'NR==1{print $2}')

case "$1" in
    on)  TURN_ON=1 ;;
    off) TURN_ON=0 ;;
    *)   { [ "$GAMEMODE" = "true" ] || [ "$GAMEMODE" = 1 ]; } && TURN_ON=1 || TURN_ON=0 ;;
esac

if [ "$TURN_ON" = 1 ]; then
    # First, before the game allocates: the engines hold ~1.4 GB of VRAM
    "$THEMER" wpe-pause
    # Quickshell wallpaper (~160 MB) and desktop HUD (~190 MB) leave their VRAM to the game; awww keeps the still frame
    systemctl --user stop qs@wallpaper.service
    qs ipc call hud gamePause true >/dev/null 2>&1
    # Cyberpunk only: the gsr replay holds ~220 MB of VRAM (capture + encoder; the buffer itself is in RAM).
    # Background: at gamemode start the launcher may not have spawned the game yet.
    (
        for _ in $(seq 1 30); do
            if pgrep -f 'REDprelauncher[.]exe|bin.x64.Cyberpunk2077[.]exe' >/dev/null; then
                gsr-ui-cli stop-replay && touch "/run/user/$(id -u)/gsr-replay-paused"
                break
            fi
            sleep 1
        done
    ) >/dev/null 2>&1 &
    # Machine-only additions, outside dotfiles
    [ -x "$PRIVATE" ] && "$PRIVATE" on
    he 'hl.config({
        animations  = { enabled = false },
        decoration  = {
            shadow          = { enabled = false },
            blur            = { enabled = false },
            rounding        = 0,
            screen_shader   = "",
            dim_inactive    = false,
        },
        general     = { gaps_in = 0, gaps_out = 0, border_size = 1 },
        plugin      = {
            borders_plus_plus = { add_borders = 0 },
        },
    })'
    # Shader gia' spento sopra → ora si puo' riattivare il damage tracking.
    # Chiamata separata: dentro una sola table Lua l'ordine di applicazione
    # non e' garantito e Hyprland rialzerebbe l'error overlay.
    he 'hl.config({ debug = { damage_tracking = 2 } })'
    hyprctl notify 1 4000 "rgb(00ff9d)" "  GAMEMODE ON"
else
    # do NOT use `hyprctl reload`: in Lua mode re-execute `hl.plugin.load` +
    # `monitor_priority` + `max_workspaces` on top of config, re-assigning
    # the workspaces and moving focus on another monitor.
    # damage_tracking = 0 PRIMA dello shader: cyberpunk.frag usa la uniform
    # `time`, che Hyprland accetta solo senza damage tracking. Ordine invertito
    # → error overlay "Screen shader uses uniform 'time'".
    he 'hl.config({ debug = { damage_tracking = 0 } })'
    he 'hl.config({
        animations = { enabled = true },
        decoration = {
            shadow          = { enabled = true },
            blur            = { enabled = true },
            rounding        = 34,   -- keep in sync with lua/look-and-feel.lua
            screen_shader   = os.getenv("HOME") .. "/.config/hypr/shaders/cyberpunk.frag",
            dim_inactive    = true,
        },
        general     = { gaps_in = 4, gaps_out = 12, border_size = 2 },
        plugin      = {
            borders_plus_plus = {add_borders = 2 },
        },
    })'
    # Only a replay this script stopped comes back
    rm "/run/user/$(id -u)/gsr-replay-paused" 2>/dev/null && gsr-ui-cli start-replay >/dev/null 2>&1
    systemctl --user start qs@wallpaper.service
    qs ipc call hud gamePause false >/dev/null 2>&1
    "$THEMER" wpe-resume
    [ -x "$PRIVATE" ] && "$PRIVATE" off
    hyprctl notify 1 4000 "rgb(ea00d9)" "  GAMEMODE OFF"
fi
