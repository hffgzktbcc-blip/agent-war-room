#!/bin/zsh
# Install the watchdog as a LaunchAgent so it starts at login.
# It fills the template with your $HOME and this folder, writes it to ~/Library/LaunchAgents and loads it.
#   ./install-launchagent.sh            install
#   ./install-launchagent.sh remove     uninstall
# Use `./install-launchagent.sh print` to just show the filled-in plist.
source "${0:A:h}/lib.sh"
LABEL=com.example.warroom-watchdog
DEST="$HOME/Library/LaunchAgents/$LABEL.plist"
fill() { sed -e "s|__AWR_DIR__|$AWR_DIR|g" -e "s|__HOME__|$HOME|g" "$AWR_DIR/launchd/$LABEL.plist.template"; }
case "$1" in
  print) fill ;;
  remove) launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null; rm -f "$DEST"; echo "removed" ;;
  *) mkdir -p "$HOME/Library/LaunchAgents" "$AWR_HOME/logs"
     fill > "$DEST"; plutil -lint "$DEST" || exit 1
     launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
     launchctl bootstrap "gui/$(id -u)" "$DEST" && echo "installed $DEST (starts at every login)" ;;
esac
