# platform: macOS-only -- Mac OS X 10.9's xnu loses a SIGTERM that lands while the child execs (shipyard QUEUE 241)
#   usage: python3.15 -I tests/terminate-resend-test.py [N]
#          Proves patches/multiprocessing-resend-sigterm-10.9.patch on a 10.9 guest, deterministically
#          on any host: each of N (default 20) spawn children ignores SIGTERM for 300 ms, so terminate()'s
#          first signal is lost for certain, as the kernel's race loses it; join(10) must still reap
#          every child, which only the patch's resend at 1 s does. Exit 1 when one is left alive.
import multiprocessing as mp
import signal
import sys
import time


def ignore_first_term(ready):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    ready.set()
    time.sleep(0.3)
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
    time.sleep(60)


def main(n):
    ctx = mp.get_context('spawn')
    slowest = 0.0
    for i in range(n):
        ready = ctx.Event()
        p = ctx.Process(target=ignore_first_term, args=(ready,))
        p.start()
        ready.wait(30)
        t = time.monotonic()
        p.terminate()
        p.join(10)
        if p.is_alive():
            p.kill()
            p.join()
            print(f'FAIL child {i + 1} of {n} outlived terminate() and join(10): its first SIGTERM was'
                  ' lost and nothing sent it again', flush=True)
            return 1
        slowest = max(slowest, time.monotonic() - t)
    print(f'PASS terminate() reaped all {n} children whose first SIGTERM was lost, the slowest in'
          f' {slowest:.1f} s', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main(int(sys.argv[1]) if len(sys.argv) > 1 else 20))
