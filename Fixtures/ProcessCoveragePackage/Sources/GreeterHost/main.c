//
//  main.c
//  GreeterHost
//
//  A host that loads the plugin at the path its first argument gives, and passes each line of its standard input to
//  the plugin, printing the plugin's reply. It isn't built with code coverage.
//

#include <dlfcn.h>
#include <pthread.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *(*handle)(const char *);

// Works on a line "later:<milliseconds>:<line>" that many milliseconds after its reply, as an app does after a UI step
// returns.
static useconds_t delay;

static void *later(void *line) {
    usleep(delay);
    free(handle((const char *)line));
    free(line);
    return NULL;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: GreeterHost <plugin>\n");
        return 2;
    }
    void *plugin = dlopen(argv[1], RTLD_NOW);
    if (plugin == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    handle = (char *(*)(const char *))dlsym(plugin, "greeter_handle");
    if (handle == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    char line[1024];
    while (fgets(line, sizeof line, stdin) != NULL) {
        line[strcspn(line, "\n")] = 0;
        if (strncmp(line, "later:", 6) == 0) {
            char *rest = NULL;
            delay = (useconds_t)strtol(line + 6, &rest, 10) * 1000;
            pthread_t thread;
            if (rest != NULL && *rest == ':' && pthread_create(&thread, NULL, later, strdup(rest + 1)) == 0) pthread_detach(thread);
            printf("queued\n");
            fflush(stdout);
            continue;
        }
        char *reply = handle(line);
        printf("%s\n", reply);
        fflush(stdout);
        free(reply);
    }
    return 0;
}
