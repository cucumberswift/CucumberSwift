//
//  main.c
//  GreeterHost
//
//  A host that loads the plugin at the path its first argument gives, and passes each line of its standard input to
//  the plugin, printing the plugin's reply. It isn't built with code coverage.
//

#include <dlfcn.h>
#include <stdatomic.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *(*handle)(const char *);

// A line "later:<milliseconds>:<line>" is worked on that many milliseconds after its reply, as an app does after a UI
// step returns. Each such line has its own job, and the line "pending" replies with the number of jobs not yet done.
typedef struct {
    long delay;
    char *line;
} job;

static atomic_int outstanding;

static void *later(void *argument) {
    job *work = argument;
    struct timespec pause = { .tv_sec = work->delay / 1000, .tv_nsec = (work->delay % 1000) * 1000000L };
    nanosleep(&pause, NULL);
    free(handle(work->line));
    free(work->line);
    free(work);
    atomic_fetch_sub(&outstanding, 1);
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
        if (strcmp(line, "pending") == 0) {
            printf("%d\n", atomic_load(&outstanding));
            fflush(stdout);
            continue;
        }
        if (strncmp(line, "later:", 6) == 0) {
            char *rest = NULL;
            long milliseconds = strtol(line + 6, &rest, 10);
            int queued = 0;
            if (rest != NULL && *rest == ':') {
                job *work = malloc(sizeof(job));
                work->delay = milliseconds;
                work->line = strdup(rest + 1);
                atomic_fetch_add(&outstanding, 1);
                pthread_t thread;
                if (pthread_create(&thread, NULL, later, work) == 0) {
                    pthread_detach(thread);
                    queued = 1;
                } else {
                    atomic_fetch_sub(&outstanding, 1);
                    free(work->line);
                    free(work);
                }
            }
            printf("%s\n", queued ? "queued" : "not queued");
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
