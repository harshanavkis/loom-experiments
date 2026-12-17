# after the crash: wait for the owner's login, both cards back to their own flash image over the cable, then a reboot so that they are found with it
O=$HOME/loom-experiments/hacc/20261217_bytes_two_cards; G=hacc-gpu-u55c-01
while ! timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=8 $G true 2> /dev/null; do sleep 2; done; echo "login works $(TZ=Europe/Zurich date +%T)"
timeout 220 ssh -o BatchMode=yes $G 'bash -s' < $O/recover_remote.sh 2> /dev/null | grep -E '^(found|Q |BOTH)' | tee $O/recover_cards.log
if grep -q 'BOTH DEFAULT' $O/recover_cards.log; then echo "RECOVER: nothing to do"
elif [ "$(grep -c 'BOOT OK' $O/recover_cards.log)" = 2 ]; then timeout 40 ssh -tt -o BatchMode=yes $G 'export TERM=xterm; sudo -n /usr/local/bin/hdev reboot --yes' > /dev/null 2>&1 < /dev/null; echo "RECOVER: rebooting $(TZ=Europe/Zurich date +%T)"
else echo "RECOVER: a card did not restart"; fi
