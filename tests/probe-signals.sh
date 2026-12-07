#!/bin/sh
# platform: macOS-only -- a throwaway probe for recaulk, run in the 10.9 guest on branch probe-signals only
set -u
py=/usr/local/mavergreen/python315/bin/python3.15
out="$PWD/probe-out"; mkdir -p "$out"
sampler() {
  sampled=" "
  while :; do
    ts="$(date +%H:%M:%S)"
    for pid in $(pgrep -f python3.15); do
      kq="$(lsof -p "$pid" 2>/dev/null | grep -c KQUEUE)"; fds="$(lsof -p "$pid" 2>/dev/null | wc -l | tr -d ' ')"
      th="$(ps -M "$pid" 2>/dev/null | sed 1d | wc -l | tr -d ' ')"; et="$(ps -o etime= -p "$pid" | tr -d ' ')"
      echo "$ts pid=$pid etime=$et kqueues=$kq fds=$fds threads=$th $(ps -o command= -p "$pid" | cut -c1-90)"
    done >> "$out/samples.txt"
    # a process (python or not) alive over 4 minutes under a test worker is a hang candidate: sample it once
    for pid in $(ps -axo pid=,etime= | awk '$2 ~ /^[0-9]+:[0-9]+$/ { split($2, t, ":"); if (t[1] >= 4) print $1 } $2 ~ /-|:.*:/ { print $1 }'); do
      case "$sampled" in *" $pid "*) continue ;; esac
      ps -o command= -p "$pid" | grep -q -E "python3\.15|sleep" || continue
      ps -o command= -p "$pid" | grep -q "regrtest.sh\|-m test " && continue
      sampled="$sampled$pid "
      { echo "== $ts sample of $pid (ppid $(ps -o ppid= -p "$pid")): $(ps -o command= -p "$pid" | cut -c1-120)"
        sample "$pid" 3 2>&1 | sed -n '1,80p'; } >> "$out/hangs.txt"
    done
    sleep 60
  done
}
sampler & sp=$!
REGRTEST_CONTEXT=installed REGRTEST_JOBS=2 sh tests/regrtest.sh "$py" tests/known-failures/x86_64-10.9.txt > "$out/regrtest.log" 2>&1; rc=$?
kill "$sp" 2>/dev/null
echo "== regrtest rc=$rc"; grep -E "^Total tests|^Result:|^FAIL: (listed|failed)|Timeout \(0:10" "$out/regrtest.log"
echo "== kqueue/thread/fd peaks per pid (max over samples)"
awk '{ split($2,a,"="); p=a[2]; for (i=3;i<=6;i++) { split($i,b,"="); if (b[2]+0 > m[p,b[1]]) m[p,b[1]]=b[2]+0 } c[p]=c[p]+1 } END { for (k in c) print k, "samples=" c[k], "kqueues=" m[k,"kqueues"], "fds=" m[k,"fds"], "threads=" m[k,"threads"] }' "$out/samples.txt" | sort -t= -k3 -n -r | head -15
echo "== long-lived main process over time"; head -1 "$out/samples.txt" >/dev/null; grep -E "regrtest|-m test" "$out/samples.txt" | awk '{print $1, $3, $4, $5, $6}' | awk 'NR % 3 == 1' | head -40
echo "== hang samples"; cat "$out/hangs.txt" 2>/dev/null | head -200 || echo none
