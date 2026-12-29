#!/usr/bin/env python3
"""疑似端末の中でコマンドを実行する（標準ライブラリだけを使う）。

設計: docs/design/03c-integration-tests.md 3.7 節

  pty_run.py LOG COMMAND [ARGS...]
  pty_run.py --no-terminal COMMAND [ARGS...]

コマンドの制御端末と標準入力を、新しい疑似端末にする。標準出力と標準エラーは、このスクリプトの
ものをそのまま渡す。端末を通らないので、復帰文字などは足されず、2 つが混ざることもない。
コマンドが端末に直接書いたものは、LOG に保存する。端末に入力は送らない。
--no-terminal では、逆に、制御端末の無い新しいセッションで実行する。標準入力は /dev/null にする。

終了コードは、コマンドのもの（シグナルで終わったときは 128 を足した番号）。
TERM、INT、HUP を受けたら、そのセッションのプロセスをすべて終わらせてから、128 を足した番号で終わる。
"""

import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

STOP_SIGNALS = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)
GRACE = 1.0  # HUP を送ってから、KILL を送るまでの時間（秒）
REAP = 2.0  # KILL を送ってから、直接の子の終了を待つ時間の上限（秒）


class Stopped(Exception):
    pass


def stop(number, _frame):
    raise Stopped(number)


def start(command, terminal):
    """子プロセスを、新しいセッションの中で始める。terminal なら、疑似端末を制御端末にする"""
    out, err = os.dup(1), os.dup(2)
    pid, master = pty.fork() if terminal else (os.fork(), None)
    if pid:
        os.close(out)
        os.close(err)
        return pid, master
    try:
        # 端末から起動したときと同じにする。Python は SIGPIPE を無視し、背景で起動されると、
        # INT と QUIT も無視されている
        for number in STOP_SIGNALS + (signal.SIGQUIT, signal.SIGPIPE, signal.SIGXFSZ):
            signal.signal(number, signal.SIG_DFL)
        if terminal:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
        else:
            os.setsid()
            os.dup2(os.open(os.devnull, os.O_RDONLY), 0)
        os.dup2(out, 1)
        os.dup2(err, 2)
        os.execvp(command[0], command)
    except OSError as error:
        os.write(err, ("error: %s: %s\n" % (command[0], error.strerror)).encode())
    finally:
        os._exit(127)


def session_members(session):
    """セッションに残っているプロセス。/proc が無い OS では、先頭のグループだけを調べる"""
    try:
        names = os.listdir("/proc")
    except OSError:
        names = [str(session)]
    members = []
    for name in names:
        try:
            if name.isdigit() and os.getsid(int(name)) == session:
                members.append(int(name))
        except OSError:
            pass
    return members


def kill_all(session, number):
    for pid in session_members(session):
        try:
            os.kill(pid, number)
        except OSError:
            pass
    try:
        os.killpg(session, number)
    except OSError:
        pass


def reap(pid):
    """終わっていれば終了コードを返す"""
    done, status = os.waitpid(pid, os.WNOHANG)
    if not done:
        return None
    if os.WIFSIGNALED(status):
        return 128 + os.WTERMSIG(status)
    return os.WEXITSTATUS(status)


def finish(pid):
    """新しいセッションのプロセスを、すべて終わらせる"""
    for number in STOP_SIGNALS:
        signal.signal(number, signal.SIG_IGN)
    kill_all(pid, signal.SIGHUP)
    time.sleep(GRACE)
    # 調べたあとに増えたものも残さないよう、繰り返す
    for _ in range(5):
        kill_all(pid, signal.SIGKILL)
        time.sleep(0.05)
    # 直接の子を、ゾンビとして残さない。回収するとセッションの番号が使い回されうるので、最後に行う
    deadline = time.monotonic() + REAP
    while reap(pid) is None and time.monotonic() < deadline:
        time.sleep(0.05)


def copy(master, log, wait):
    """端末への出力を LOG に写す。端末を開いているプロセスが無くなったら False を返す"""
    while select.select([master], [], [], wait)[0]:
        try:
            data = os.read(master, 65536)
        except OSError:
            return False
        if not data:
            return False
        log.write(data)
        wait = 0
    return True


def main():
    if len(sys.argv) < 3:
        print("usage: pty_run.py LOG|--no-terminal COMMAND [ARGS...]", file=sys.stderr)
        return 2
    terminal = sys.argv[1] != "--no-terminal"
    with open(sys.argv[1] if terminal else os.devnull, "wb", buffering=0) as log:
        for number in STOP_SIGNALS:
            signal.signal(number, stop)
        pid, master = start(sys.argv[2:], terminal)
        try:
            opened = terminal
            while True:
                code = reap(pid)
                # コマンドが終わったら、端末を開いたままのプロセスがあっても待たない
                if code is not None:
                    if opened:
                        copy(master, log, 0)
                    return code
                if opened:
                    opened = copy(master, log, 0.05)
                else:
                    time.sleep(0.05)
        except Stopped as stopped:
            finish(pid)
            return 128 + stopped.args[0]


if __name__ == "__main__":
    sys.exit(main())
