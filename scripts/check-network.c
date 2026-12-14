// Standalone test. Only the local loopback interface is used.
#include "MultitouchSupportShim.h"
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

int main(void) {
    struct sockaddr_in addr = { .sin_len = sizeof(addr), .sin_family = AF_INET,
                                .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t size = sizeof(addr);
    int server = socket(AF_INET, SOCK_STREAM, 0);
    if (bind(server, (struct sockaddr *)&addr, size) || listen(server, 1) ||
        getsockname(server, (struct sockaddr *)&addr, &size)) return 1;
    if (restrictDirectNetworking()) return 2;
    int client = socket(AF_INET, SOCK_STREAM, 0);
    if (client < 0 || connect(client, (struct sockaddr *)&addr, size) != -1 ||
        errno != EPERM) return 3;
    addr.sin_port = 0;
    if (bind(client, (struct sockaddr *)&addr, size) != -1 || errno != EPERM) return 4;
    close(client);
    close(server);
    puts("Loopback TCP connect and bind denied");
}
