tmux-work() {
    local name="work"
    local dir="$HOME/workspaces"

    # Reattach if the session already exists.
    if tmux has-session -t "$name" 2>/dev/null; then
        tmux attach -t "$name"
        return
    fi

    # 1: Neovim
    tmux new-session -d -s "$name" -n nvim -c "$dir"
    tmux send-keys -t "$name:nvim" 'nvim .' C-m

    # 2: Normal shell
    tmux new-window -t "$name" -n shell -c "$dir"

    # 3: Monitoring
    tmux new-window -t "$name" -n monitor -c "$dir"

    # Start with one full-size pane.
    local top_left_pane
    top_left_pane="$(tmux display-message -p -t "$name:monitor" '#{pane_id}')"

    # Small bottom pane (~25% height).
    local bottom_pane
    bottom_pane="$(
        tmux split-window \
            -v \
            -l 35% \
            -t "$top_left_pane" \
            -c "$dir" \
            -P -F '#{pane_id}'
    )"

    # Split the large top area in two.
    local top_right_pane
    top_right_pane="$(
        tmux split-window \
            -h \
            -t "$top_left_pane" \
            -c "$dir" \
            -P -F '#{pane_id}'
    )"

    tmux send-keys -t "$top_left_pane" 'top' C-m
    tmux send-keys -t "$top_right_pane" 'nvtop' C-m
    tmux send-keys -t "$bottom_pane" 'htop' C-m

    # Start in window 1.
    tmux select-window -t "$name:nvim"

    tmux attach -t "$name"
}
_conda_root() {
    local root

    # Explicit override, if ever needed.
    if [ -n "${DEV_CONDA_ROOT:-}" ] &&
        [ -f "$DEV_CONDA_ROOT/bin/activate" ]; then
        printf '%s\n' "$DEV_CONDA_ROOT"
        return 0
    fi

    # Common locations.
    for root in \
        "$HOME/miniconda" \
        "$HOME/miniconda3" \
        "$HOME/anaconda3"; do
        if [ -f "$root/bin/activate" ]; then
            printf '%s\n' "$root"
            return 0
        fi
    done

    echo "Could not find a Conda installation." >&2
    return 1
}
conda-on() {
    local root
    root="$(_conda_root)" || return 1

    source "$root/bin/activate"
}

tconda() {
    if [ -z "${TMUX:-}" ]; then
        echo "tconda must be run inside tmux"
        return 1
    fi

    local root env pane

    root="$(_conda_root)" || return 1

    # Query Conda without activating it in the current shell.
    env="$(
        "$root/bin/conda" env list |
            awk 'NF && $1 !~ /^#/ { print $1 }' |
            fzf --prompt="Conda env > "
    )"

    [ -n "$env" ] || return

    # Create a new tmux window in the current directory.
    pane="$(
        tmux new-window \
            -n "$env" \
            -c "$PWD" \
            -P -F '#{pane_id}'
    )"

    # Activate Conda only in the new window.
    tmux send-keys \
        -t "$pane" \
        "source \"$root/bin/activate\" \"$env\"" \
        C-m
}

# Start a Python script/module paused until a debugger attaches on port 5678
# (override with DBG_PORT=...), e.g. a launch.json "attach" entry run from nvim-dap.
# uv projects get debugpy via --with; otherwise the active env's python is used
# (conda), which needs debugpy installed.
dbg() {
    local port="${DBG_PORT:-5678}"
    if [ -f pyproject.toml ] || [ -f uv.lock ]; then
        uv run --with debugpy python -m debugpy --listen "$port" --wait-for-client "$@"
    else
        python -m debugpy --listen "$port" --wait-for-client "$@"
    fi
}
