
# Conterm X pane hooks (appended to the bundled Ghostty zsh integration
# at build time). CONTERM_PANE_ID identifies this shell's pane.
#
# An instance run against a staged user home (CONTERM_USER_HOME) hands it
# to its shells. This runs from .zshenv, after login(1) has reset HOME and
# before .zprofile / .zshrc, so the staged home's rc files and history
# take over and every `$HOME/.conterm` path below meets the app's.
if [[ -n "$CONTERM_USER_HOME" && -d "$CONTERM_USER_HOME" ]]; then
    export HOME="$CONTERM_USER_HOME"
    export ZDOTDIR="$CONTERM_USER_HOME"
fi


# Session restore (RestoreHandoff in the app). A restored pane's saved
# scrollback is printed here, before the rc files draw anything. A Claude
# session that was running resumes at the first prompt, ahead of every other
# precmd hook. Each file is taken by renaming it, since the app types the
# line itself for a shell that leaves the file in place, and the variables
# are dropped so shells started from this one don't act on them again.
if [[ -n "$CONTERM_RESTORE_SCROLLBACK" ]]; then
    if command mv -f -- "$CONTERM_RESTORE_SCROLLBACK" "$CONTERM_RESTORE_SCROLLBACK.zsh" 2>/dev/null; then
        command cat -- "$CONTERM_RESTORE_SCROLLBACK.zsh"
        command rm -f -- "$CONTERM_RESTORE_SCROLLBACK.zsh"
    fi
fi
builtin unset CONTERM_RESTORE_SCROLLBACK
if [[ -n "$CONTERM_RESTORE_COMMAND" ]]; then
    builtin typeset -g _conterm_restore_file="$CONTERM_RESTORE_COMMAND"
    _conterm_restore_precmd() {
        precmd_functions=(${precmd_functions:#_conterm_restore_precmd})
        local f="$_conterm_restore_file" cmd
        builtin unset _conterm_restore_file
        if command mv -f -- "$f" "$f.zsh" 2>/dev/null; then
            cmd="$(<"$f.zsh")"
            command rm -f -- "$f.zsh"
            [[ -n "$cmd" ]] && builtin eval "$cmd"
        fi
        builtin unfunction _conterm_restore_precmd
    }
    builtin typeset -ag precmd_functions
    precmd_functions=(_conterm_restore_precmd $precmd_functions)
fi
builtin unset CONTERM_RESTORE_COMMAND

# The command line being run, for `cx ls` and anything waiting on it. Ghostty's
# own hook marks the start of a command without saying which.
if [[ -n "$CX_PANE" ]]; then
    _conterm_cmdline_preexec() {
        builtin emulate -L zsh -o extended_glob -o no_multibyte
        local MATCH MBEGIN MEND s="${1[1,2000]}"
        builtin print -rnu "${_ghostty_fd:-1}" -- $'\e]133;C;cmdline_url='"${s//(#m)[^a-zA-Z0-9_.~-]/%${(l:2::0:)$(([##16]#MATCH))}}"$'\a'
    }
    preexec_functions+=(_conterm_cmdline_preexec)
fi
