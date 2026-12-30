/* WSTP stand-in: acknowledge startup with shutdown, then hold process exit
 * independently of the link. Never evaluate the incoming packet. */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <unistd.h>
#include <wstp.h>

int main(int argc, char **argv) {
    alarm(10);
    WSENV env = WSInitialize(NULL);
    int error = 0;
    WSLINK link = WSOpenArgcArgv(env, argc, argv, &error);
    if (!link || !WSActivate(link) || WSNextPacket(link) != EVALUATEPKT || !WSNewPacket(link) ||
        !WSPutFunction(link, "ReturnPacket", 1) || !WSPutString(link, "shutdown") ||
        !WSEndPacket(link) || !WSFlush(link)) return 1;
    WSNextPacket(link);
    WSClose(link);
    WSDeinitialize(env);

    printf("%ld\n", (long)getpid());
    fflush(stdout);
    FILE *gate = fopen("release", "r");
    return gate && fgetc(gate) == 'x' ? 0 : 1;
}
