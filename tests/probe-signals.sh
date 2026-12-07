#!/bin/sh
# platform: macOS-only -- a throwaway probe for recaulk, run in the 10.9 guest on branch probe-signals only
set -u
py=/usr/local/mavergreen/python315/bin/python3.15
echo "== kextstat"; kextstat | grep -i recaulk || echo "no Recaulk kext loaded"
echo "== kill a child, close_fds True vs False (100 each)"
"$py" -I - <<'PY'
import subprocess, sys, time, signal
def trial(cf):
    p = subprocess.Popen([sys.executable, "-I", "-c", "import time; time.sleep(30)"], close_fds=cf)
    time.sleep(0.2); p.send_signal(signal.SIGTERM)
    try:
        p.wait(10); return p.returncode
    except subprocess.TimeoutExpired:
        p.kill(); return "hang"
for cf in (True, False):
    t = time.time(); r = [trial(cf) for _ in range(100)]
    print(f"close_fds={cf}: hangs={r.count('hang')} not-SIGTERM={sum(1 for x in r if x not in ('hang', -15))} codes={sorted(set(map(str, r)))} {time.time()-t:.0f}s")
PY
echo "== the failing tests, 5 rounds each, -j2 as in CI"
for i in 1 2 3 4 5; do
  "$py" -m test -j2 --timeout 300 \
    -m '*test_killed_child*' -m '*test_many_processes*' -m '*test_interrupt*' -m '*test_subprocess_send_signal*' \
    test_concurrent_futures.test_process_pool test_multiprocessing_spawn.test_processes \
    test_multiprocessing_forkserver.test_processes test_asyncio.test_events test_multiprocessing_main_handling 2>&1 \
    | grep -E "^Result:|failed|Timeout" | sed "s/^/round $i: /"
done
