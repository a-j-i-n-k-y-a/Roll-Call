// rollcall-send: forwards a Claude Code hook event to the Roll Call widget.
//
// Usage: rollcall-send event|wait      (hook JSON arrives on stdin)
//   event  fire and forget; prints nothing.
//   wait   holds until the widget answers, then prints the widget's decision
//          (used for permission prompts and questions).
//
// Fails open: if the widget is not running this exits 0 with no output,
// so Claude Code behaves exactly as if the hook were not installed.

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

// Name of the terminal device (e.g. "ttys003") this hook's session runs in.
// Walks up the parent chain because the hook itself may have no terminal.
static void find_tty(char *out, size_t cap) {
    out[0] = 0;
    pid_t pid = getpid();
    for (int depth = 0; depth < 8 && pid > 1; depth++) {
        struct kinfo_proc kp;
        size_t len = sizeof kp;
        int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
        if (sysctl(mib, 4, &kp, &len, NULL, 0) != 0 || len == 0) return;
        if (kp.kp_eproc.e_tdev != NODEV) {
            char *name = devname(kp.kp_eproc.e_tdev, S_IFCHR);
            if (name) strlcpy(out, name, cap);
            return;
        }
        pid = kp.kp_eproc.e_ppid;
    }
}

static int write_all(int fd, const char *buf, size_t n) {
    while (n > 0) {
        ssize_t w = write(fd, buf, n);
        if (w <= 0) return -1;
        buf += w;
        n -= (size_t)w;
    }
    return 0;
}

static const char *env(const char *name) {
    const char *v = getenv(name);
    return (v && !strchr(v, '\n')) ? v : "";
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "event";
    int wait = strcmp(mode, "wait") == 0;
    if (!wait) mode = "event";

    const char *home = getenv("HOME");
    if (!home) return 0;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    if (snprintf(addr.sun_path, sizeof addr.sun_path, "%s/.rollcall/sock", home) >= (int)sizeof addr.sun_path) return 0;

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0) return 0;  // widget not running
    signal(SIGPIPE, SIG_IGN);
    struct timeval tv = {3, 0};
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);

    char tty[64];
    find_tty(tty, sizeof tty);
    char head[1024];
    int n = snprintf(head, sizeof head, "mode=%s\ntty=%s\nbundle=%.200s\nterm=%.100s\nentry=%.100s\n\n",
                     mode, tty, env("__CFBundleIdentifier"), env("TERM_PROGRAM"), env("CLAUDE_CODE_ENTRYPOINT"));
    if (n < 0 || n >= (int)sizeof head || write_all(fd, head, (size_t)n) != 0) return 0;

    char buf[65536];
    ssize_t r;
    while ((r = read(STDIN_FILENO, buf, sizeof buf)) > 0) {
        if (write_all(fd, buf, (size_t)r) != 0) return 0;
    }
    if (write_all(fd, "\0", 1) != 0) return 0;

    if (wait) {
        while ((r = read(fd, buf, sizeof buf)) > 0) {
            if (write_all(STDOUT_FILENO, buf, (size_t)r) != 0) break;
        }
    }
    close(fd);
    return 0;
}
