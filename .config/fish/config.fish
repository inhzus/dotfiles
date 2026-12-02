set -x EDITOR vim
set -x LC_ALL en_US.UTF-8
set -x TZ Asia/Singapore

set fish_command_timer_min_cmd_duration 1000

fish_add_path /opt/homebrew/bin $HOME/.local/bin /Applications/WezTerm.app/Contents/MacOS/

set -x VCPKG_ROOT $HOME/vcpkg
bind ctrl-c cancel-commandline
bind \e\x7F backward-kill-path-component
