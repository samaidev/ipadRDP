/*
 * myrdpfwd - tiny TCP relay for iOS.
 *
 * The aitun tunnel on the iPad can expose only one HTTP port, and it forwards
 * that port to 127.0.0.1 on the device. This relay listens on 127.0.0.1:8080
 * and forwards every connection to the Windows PC that runs myrdp, so the
 * public tunnel URL works for both SSH (22) and myrdp (8080).
 *
 * usage: myrdpfwd <listen_host> <listen_port> <target_host> <target_port>
 * default:       127.0.0.1     8080          192.168.3.20   8080
 *
 * Plain POSIX sockets + poll. No dependencies beyond libSystem.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#define MAX_CONN 64
#define BUF_SIZE 32768

struct conn {
    int used;
    int fd[2];        /* 0 = client (aitun), 1 = target (myrdp PC) */
    unsigned char buf[2][BUF_SIZE]; /* buf[d]: bytes read from side d, to write to side 1-d */
    size_t len[2];
    int eof[2];
};

static struct conn conns[MAX_CONN];
static struct sockaddr_in target_addr;
static volatile sig_atomic_t stop_flag = 0;

static void on_signal(int sig) {
    (void)sig;
    stop_flag = 1;
}

static void set_nonblock(int fd) {
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
}

static void close_conn(struct conn *c) {
    if (c->fd[0] >= 0) close(c->fd[0]);
    if (c->fd[1] >= 0) close(c->fd[1]);
    c->fd[0] = c->fd[1] = -1;
    c->len[0] = c->len[1] = 0;
    c->eof[0] = c->eof[1] = 0;
    c->used = 0;
}

/* Connect to the target with a short timeout. Returns fd or -1. */
static int connect_target(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    set_nonblock(fd);
    int rc = connect(fd, (struct sockaddr *)&target_addr, sizeof(target_addr));
    if (rc < 0 && errno != EINPROGRESS) {
        close(fd);
        return -1;
    }
    if (rc < 0) {
        struct pollfd p;
        p.fd = fd;
        p.events = POLLOUT;
        p.revents = 0;
        rc = poll(&p, 1, 4000);
        if (rc <= 0) {
            close(fd);
            return -1;
        }
        int err = 0;
        socklen_t el = sizeof(err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &el) < 0 || err != 0) {
            close(fd);
            return -1;
        }
    }
    return fd;
}

static void accept_clients(int listen_fd) {
    for (;;) {
        int cfd = accept(listen_fd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            return;
        }
        set_nonblock(cfd);
        int nodelay = 1;
        setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));

        int slot = -1;
        for (int i = 0; i < MAX_CONN; i++) {
            if (!conns[i].used) { slot = i; break; }
        }
        if (slot < 0) {
            close(cfd);
            continue;
        }
        int tfd = connect_target();
        if (tfd < 0) {
            close(cfd);
            continue;
        }
        setsockopt(tfd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));
        struct conn *c = &conns[slot];
        memset(c, 0, sizeof(*c));
        c->used = 1;
        c->fd[0] = cfd;
        c->fd[1] = tfd;
    }
}

static int handle_io(struct conn *c) {
    /* Write data that waits for the peer. */
    for (int side = 0; side < 2; side++) {
        int src = 1 - side; /* buf[src] is to be written to fd[side] */
        if (c->len[src] == 0) continue;
        ssize_t n = send(c->fd[side], c->buf[src], c->len[src], 0);
        if (n > 0) {
            if ((size_t)n < c->len[src]) memmove(c->buf[src], c->buf[src] + n, c->len[src] - (size_t)n);
            c->len[src] -= (size_t)n;
        } else if (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
            return -1;
        }
    }
    /* Read new data from both sides. */
    for (int side = 0; side < 2; side++) {
        if (c->eof[side]) continue;
        if (c->len[side] >= BUF_SIZE) continue;
        ssize_t n = recv(c->fd[side], c->buf[side] + c->len[side], BUF_SIZE - c->len[side], 0);
        if (n > 0) {
            c->len[side] += (size_t)n;
        } else if (n == 0) {
            c->eof[side] = 1;
            shutdown(c->fd[1 - side], SHUT_WR);
        } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
            return -1;
        }
    }
    if (c->eof[0] && c->eof[1] && c->len[0] == 0 && c->len[1] == 0) return -1;
    return 0;
}

int main(int argc, char **argv) {
    const char *listen_host = argc > 1 ? argv[1] : "127.0.0.1";
    int listen_port = argc > 2 ? atoi(argv[2]) : 8080;
    const char *target_host = argc > 3 ? argv[3] : "192.168.3.20";
    int target_port = argc > 4 ? atoi(argv[4]) : 8080;

    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);

    memset(&target_addr, 0, sizeof(target_addr));
    target_addr.sin_family = AF_INET;
    target_addr.sin_port = htons((unsigned short)target_port);
    if (inet_pton(AF_INET, target_host, &target_addr.sin_addr) != 1) {
        fprintf(stderr, "myrdpfwd: bad target host %s\n", target_host);
        return 1;
    }

    int listen_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (listen_fd < 0) {
        perror("myrdpfwd: socket");
        return 1;
    }
    int one = 1;
    setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in la;
    memset(&la, 0, sizeof(la));
    la.sin_family = AF_INET;
    la.sin_port = htons((unsigned short)listen_port);
    if (inet_pton(AF_INET, listen_host, &la.sin_addr) != 1) {
        fprintf(stderr, "myrdpfwd: bad listen host %s\n", listen_host);
        return 1;
    }
    if (bind(listen_fd, (struct sockaddr *)&la, sizeof(la)) < 0) {
        perror("myrdpfwd: bind");
        return 1;
    }
    if (listen(listen_fd, 16) < 0) {
        perror("myrdpfwd: listen");
        return 1;
    }
    set_nonblock(listen_fd);

    for (int i = 0; i < MAX_CONN; i++) {
        conns[i].used = 0;
        conns[i].fd[0] = conns[i].fd[1] = -1;
    }

    fprintf(stderr, "myrdpfwd: %s:%d -> %s:%d\n", listen_host, listen_port, target_host, target_port);

    while (!stop_flag) {
        struct pollfd pfds[1 + MAX_CONN * 2];
        int map[1 + MAX_CONN * 2][2];
        int nfds = 0;

        pfds[nfds].fd = listen_fd;
        pfds[nfds].events = POLLIN;
        pfds[nfds].revents = 0;
        map[nfds][0] = -1;
        map[nfds][1] = -1;
        nfds++;

        for (int i = 0; i < MAX_CONN; i++) {
            struct conn *c = &conns[i];
            if (!c->used) continue;
            for (int side = 0; side < 2; side++) {
                short ev = 0;
                if (!c->eof[side] && c->len[side] < BUF_SIZE) ev |= POLLIN;
                if (c->len[1 - side] > 0) ev |= POLLOUT;
                if (ev == 0) continue;
                pfds[nfds].fd = c->fd[side];
                pfds[nfds].events = ev;
                pfds[nfds].revents = 0;
                map[nfds][0] = i;
                map[nfds][1] = side;
                nfds++;
            }
        }

        int rc = poll(pfds, (nfds_t)nfds, 1000);
        if (rc < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (rc == 0) continue;

        int work[MAX_CONN];
        memset(work, 0, sizeof(work));

        if (pfds[0].revents & POLLIN) accept_clients(listen_fd);

        for (int k = 1; k < nfds; k++) {
            if (pfds[k].revents == 0) continue;
            int i = map[k][0];
            if (i >= 0) work[i] = 1;
        }
        for (int i = 0; i < MAX_CONN; i++) {
            if (!work[i] || !conns[i].used) continue;
            if (handle_io(&conns[i]) < 0) close_conn(&conns[i]);
        }
    }

    for (int i = 0; i < MAX_CONN; i++) {
        if (conns[i].used) close_conn(&conns[i]);
    }
    close(listen_fd);
    return 0;
}
