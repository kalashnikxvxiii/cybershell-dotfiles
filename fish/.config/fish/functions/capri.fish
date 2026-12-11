function capri --description 'Capri: capri [start|stop|toggle|status|term|body|mainframe|game on|off|voice qwen|voice original] — with no arguments it turns her on (if needed) and opens GUI and body'
    set -l sock $XDG_RUNTIME_DIR/capri-brain/llama.sock
    set -l body ~/.local/share/capri-body/Capri
    set -l dropin ~/.config/systemd/user/capri-llm.service.d/voice-qwen.conf
    # Claude brain (capri-brain): no local server to turn on, "on" means the body is awake
    set -l local 1
    test (cat ~/.local/share/capri-brain/brain 2>/dev/null; or echo claude) = claude; and set local 0
    switch "$argv[1]"
        case stop
            systemctl --user stop capri-voice.socket capri-voice-proxy capri-tts capri-llm; and echo "Capri is off, VRAM free."
            test $local = 0; and pkill -f "^$body"  # with Claude the body is all of Capri: it shuts down too
        case toggle
            # shortcut SUPER+SHIFT+C: on → turn off, off → turn on and open GUI + body
            if systemctl --user is-active -q capri-llm; or begin; test $local = 0; and pgrep -f "^$body" >/dev/null; end
                capri stop; and hyprctl notify 1 3000 "rgb(ea00d9)" "  Capri is off"
            else
                hyprctl notify 1 3000 "rgb(00f0ff)" "  Capri is waking up ($(capri-mode status | head -1 | string lower))"
                capri
            end
        case yes no
            # SUPER+SHIFT+Y/N: answers the confirmation in the bubble without giving the body focus (see soul.py)
            python3 -I -c 'import json,os,socket,sys
s=socket.socket(socket.AF_UNIX); s.settimeout(5); s.connect(os.environ["XDG_RUNTIME_DIR"]+"/capri-body.sock")
s.sendall((json.dumps({"answer": sys.argv[1]=="yes"})+"\n").encode())
sys.exit(0 if json.loads(s.makefile().readline() or "{}").get("ok") else 1)' $argv[1]
            or hyprctl notify 1 2500 "rgb(ea00d9)" "  No confirmation open"
        case game
            # on: Capri on the RX 6600, the 5070 entirely for the game (gamemode does it by itself); off: back to 5070+6600
            switch "$argv[2]"
                case on
                    capri-mode game
                case off
                    capri-mode normal
                case '*'
                    capri-mode status
            end
        case status
            if test $local = 0
                pgrep -f "^$body" >/dev/null; and echo "Capri is on (Claude brain)"; or echo "Capri is off (Claude brain)"
            else
                systemctl --user is-active -q capri-llm; and echo "Capri is on"; or echo "Capri is off"
            end
            pgrep -f "^$body" >/dev/null; and echo "Body on the desktop"; or echo "Body absent"
        case voice
            # qwen: the brain hands 8 experts to the CPU (~3.2 GB of VRAM on the 5070) and the cloned voice turns on;
            # original: Qwen turns off and the brain takes the GPU back. The body restarts with the chosen voice.
            switch "$argv[2]"
                case qwen
                    mkdir -p (dirname $dropin)
                    printf '[Service]\nEnvironment=CPU_MOE=35\n' > $dropin
                    set -f provider local
                case original
                    systemctl --user stop capri-voice.socket capri-voice-proxy capri-tts
                    rm -f $dropin
                    set -f provider retained-local
                case '' status
                    test -e $dropin; and echo "Voice: Qwen (brain with 35 experts on the CPU)"; or echo "Voice: original (Kokoro)"
                    return 0
                case '*'
                    echo "usage: capri voice [qwen|original|status]"
                    return 1
            end
            systemctl --user daemon-reload
            systemctl --user is-active -q capri-llm; and systemctl --user restart capri-llm
            test "$argv[2]" = qwen; and systemctl --user start capri-tts capri-voice.socket
            pkill -f "^$body"
            while pgrep -f "^$body" >/dev/null; sleep 0.3; end  # it saves its settings on exit: wait for it to finish
            python3 -c 'import json,sys,pathlib
p=pathlib.Path.home()/".config/Capri/cross.json"; c=json.loads(p.read_text())
c.update(VoiceProvider=sys.argv[1], Silent=False, LocalVoiceUrl="http://127.0.0.1:8899/v1", LocalVoiceName="capri", LocalVoiceFormat="wav")
p.write_text(json.dumps(c))' $provider
            capri body
            capri voice status
        case body mainframe
            if pgrep -f "^$body" >/dev/null
                test "$argv[1]" = mainframe; and echo "The body is already awake: open the Mainframe from its menu (right click)."
                return 0
            end
            ~/.local/share/capri-voice/repin-effects.sh  # after an ffmpeg update the voice would stay mute
            set -l env
            test "$argv[1]" = mainframe; and set env CAPRI_MAINFRAME=1
            env $env setsid $body >/dev/null 2>&1 </dev/null &
            disown
        case start '' term
            if test $local = 1; and not systemctl --user is-active -q capri-llm
                systemctl --user start capri-llm; or return 1
                if test "$argv[1]" != ''
                    echo -n "Capri is waking up"
                    for i in (seq 120)
                        curl -s --unix-socket $sock http://x/health 2>/dev/null | string match -q '*ok*'; and break
                        echo -n .
                        sleep 1
                    end
                    echo
                end
            end
            if test -e $dropin; and not test -e $XDG_RUNTIME_DIR/capri-mode; and not systemctl --user is-active -q capri-tts
                systemctl --user start capri-tts capri-voice.socket  # the chosen voice is Qwen
            end
            switch "$argv[1]"
                case term
                    capri-agent
                case ''
                    systemctl --user start capri-soul.socket  # no longer enabled at login
                    # the GUI shows the wake-up state by itself; detached from the terminal. The body talks to soul.py (capri-soul.socket).
                    setsid python ~/Documenti/GitHub/capri-brain/gui/capri.py >/dev/null 2>&1 &
                    disown
                    test -x $body; and capri body
            end
        case '*'
            echo "usage: capri [start|stop|toggle|status|term|body|mainframe|game on|off|voice qwen|voice original]"
            return 1
    end
end
