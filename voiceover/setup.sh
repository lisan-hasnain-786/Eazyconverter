# Lets a script run VoiceOver on this throwaway test Mac and read what it says.
sw_vers; csrutil status; whoami
now=$(date +%s)
for db in "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "/Library/Application Support/com.apple.TCC/TCC.db"; do
  for c in /bin/bash /usr/bin/osascript /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner /usr/bin/python3; do
    for s in kTCCServiceAccessibility kTCCServicePostEvent; do
      sudo sqlite3 "$db" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) VALUES ('$s','$c',1,2,3,1,'UNUSED',0,$now);" 2>&1 | head -1
    done
    for t in com.apple.systemevents com.apple.VoiceOver; do
      sudo sqlite3 "$db" "INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,last_modified) VALUES ('kTCCServiceAppleEvents','$c',1,2,3,1,0,'$t',$now);" 2>&1 | head -1
    done
  done
done
# Without this, pressing Control for VoiceOver's own keys brings up a Dictation question.
defaults write com.apple.HIToolbox AppleDictationAutoEnable -bool false
defaults write com.apple.VoiceOverTraining doNotShowSplashScreen -bool true
defaults write com.apple.VoiceOver4/default SCREnableAppleScript -bool true
sudo mkdir -p /private/var/db/Accessibility
printf a | sudo tee /private/var/db/Accessibility/.VoiceOverAppleScriptEnabled >/dev/null && echo "marker written"
sudo ls -la /private/var/db/Accessibility
start() { /System/Library/CoreServices/VoiceOver.app/Contents/MacOS/VoiceOverStarter >/dev/null 2>&1 & sleep 12; }
start; pgrep -lx VoiceOver || echo "not running"
G="$HOME/Library/Group Containers/group.com.apple.VoiceOver/Library/Preferences"; ls "$G"
osascript -e 'with timeout of 10 seconds
tell application "VoiceOver" to return content of last phrase
end timeout' 2>&1 || true
