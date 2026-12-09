#!/bin/zsh
# Tests for tunnel.sh self-heal. Uses fake cloudflared/curl and port 8799, never touches the real tunnel.
# Run: zsh webui/test_tunnel.sh
SRC=${0:A:h}; T=$(mktemp -d); mkdir -p $T/webui $T/bin
cp $SRC/tunnel.sh $T/webui/; D=$T/webui
export TUNNEL_PORT=8799 TUNNEL_CF=$T/bin/cloudflared TUNNEL_POST=$SRC/../warroom/post.sh WARROOM_LOG=$T/war.log
cat > $T/bin/cloudflared <<'X'
#!/bin/zsh
echo x >> ${FAKE_COUNT:-/dev/null}
if [[ $FAKE_MODE == 429 ]]; then echo "quick tunnel provisioning failed with status 429"; exit 1; fi
echo "https://fresh-new-url.trycloudflare.com"; while :; do sleep 1; done
X
printf '#!/bin/zsh\nprint -n ${FAKE_CODE:-200}\n' > $T/bin/curl
chmod +x $T/bin/*; export PATH=$T/bin:$PATH FAKE_COUNT=$T/count
cleanup() { pkill -f "127.0.0.1:8799" ; pkill -f "$T/bin/cloudflared"; rm -rf $T; }; trap cleanup EXIT
fail=0; check() { if eval "$2"; then print "ok   - $1"; else print "FAIL - $1"; fail=1; fi; }
alive() { [[ "$(ps -o stat= -p $1 2>/dev/null)" == [A-Y]* ]] }  # a killed child shows as zombie (Z)
reset() { pkill -f "$T/bin/cloudflared"; sleep 0.3; rm -rf $D/tunnel* $D/.tunnel-backoff $D/CURRENT_URL $T/war.log $T/count $D/../outlog; cp $SRC/tunnel.sh $D/; : > $T/war.log; }
# start a fake old quick tunnel (+ a named tunnel that must never be touched); sets OLD, NAMED
spawn() { # $1 = log contents, $2 = "old" to back-date the log
  $T/bin/cloudflared tunnel --no-autoupdate --url http://127.0.0.1:8799 >/dev/null 2>&1 & OLD=$!
  $T/bin/cloudflared tunnel --no-autoupdate --loglevel info run >/dev/null 2>&1 & NAMED=$!
  sleep 0.5; print -r -- "$1" > $D/tunnel-$OLD.log; [[ $2 == old ]] && touch -t 202001010000 $D/tunnel-$OLD.log
  print https://old-dead.trycloudflare.com > $D/CURRENT_URL; }
run() { zsh $D/tunnel.sh; }

reset; spawn "ERR Unauthorized: Tunnel not found" old; run
check "'Tunnel not found' log: old quick tunnel killed" '! alive $OLD'
check "named tunnel untouched" 'alive $NAMED'
check "new URL saved" '[[ $(cat $D/CURRENT_URL) == https://fresh-new-url.trycloudflare.com ]]'
check "one war-room line posted" '[[ $(grep -c "phone page link had died" $T/war.log) == 1 ]]'

reset; spawn "INF all good" old; FAKE_CODE=200 run
check "healthy (200): old tunnel kept" 'alive $OLD'
check "healthy: no war-room post" '! grep -q died $T/war.log'
check "healthy: URL unchanged" '[[ $(cat $D/CURRENT_URL) == https://old-dead.trycloudflare.com ]]'

reset; spawn "INF all good" old; FAKE_CODE=000 run
check "curl 000: replaced, named kept" '! alive $OLD && alive $NAMED'
reset; spawn "INF all good" old; FAKE_CODE=530 run
check "HTTP 530: replaced" '! alive $OLD && [[ $(cat $D/CURRENT_URL) == *fresh-new* ]]'
reset; spawn "INF all good" old; FAKE_CODE=404 run
check "HTTP 404 (not 5xx): kept" 'alive $OLD'
reset; spawn "INF just started"; FAKE_CODE=000 run
check "brand-new tunnel (<90 s) not judged yet" 'alive $OLD'

reset; FAKE_MODE=429 run; run; run
check "429: backoff file written" '[[ -s $D/.tunnel-backoff ]]'
check "429: only one start attempt in the 2-minute window" '(( $(wc -l < $T/count) == 1 ))'
echo $(( $(date +%s) - 130 )) > $D/.tunnel-backoff; FAKE_MODE=429 run
check "after 2 minutes it tries again" '(( $(wc -l < $T/count) == 2 ))'
reset; FAKE_MODE= run
check "success clears the backoff" '[[ ! -e $D/.tunnel-backoff && -s $D/CURRENT_URL ]]'
exit $fail
