//
//  main.c
//  GreeterHost
//
//  A host that loads the plugin at the path its first argument gives, and passes each line of its standard input to
//  the plugin, printing the plugin's reply. It isn't built with code coverage.
//

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
    char *(*handle)(const char *) = (char *(*)(const char *))dlsym(plugin, "greeter_handle");
    if (handle == NULL) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    char line[1024];
    while (fgets(line, sizeof line, stdin) != NULL) {
        line[strcspn(line, "\n")] = 0;
        char *reply = handle(line);
        printf("%s\n", reply);
        fflush(stdout);
        free(reply);
    }
    return 0;
}
