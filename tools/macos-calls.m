// macos-calls — which of the calls named on standard input this Mac's macOS has, for tools/macos12-calls.txt.
// Build it here, and run it on a Mac with the oldest macOS the driver is for; it opens no device and changes nothing:
//   make macos-calls                                       (builds build/macos-calls)
//   tools/check-macos-calls.sh --names SL2Device sl2panel ... | sort -u > names
//   build/macos-calls < names > found                      (on that Mac)
// A line in is "sym <name>" (a function, variable or class, as nm gives it) or "sel <name>" (a method). Out come the ones
// that are there, a method with a class that has it. The others go to standard error, and it exits 1.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <string.h>

// The frameworks the driver and its tools use: a name counts only if one of these, or what they load, has it.
static const char *kFrameworks[] = {
    "/System/Library/Frameworks/Foundation.framework/Foundation",
    "/System/Library/Frameworks/CoreAudio.framework/CoreAudio",
    "/System/Library/Frameworks/IOKit.framework/IOKit",
    "/System/Library/Frameworks/IOUSBHost.framework/IOUSBHost",
    "/System/Library/Frameworks/CoreMIDI.framework/CoreMIDI",
};

static bool has_method(Class c, SEL s) {
    unsigned n = 0;
    bool found = false;
    Method *m = class_copyMethodList(c, &n);
    for (unsigned i = 0; i < n && !found; i++) found = method_getName(m[i]) == s;
    free(m);
    return found;
}

// A class that implements s itself: IOUSBHost's first, as that is the framework whose methods come and go, then
// Foundation's and the runtime's. Another framework's method of the same name shows nothing, so it isn't looked at.
static const char *class_with(SEL s) {
    static const char *places[] = { "/IOUSBHost.framework/", "/Foundation.framework/", "/CoreFoundation.framework/", "/libobjc." };
    unsigned n = 0;
    Class *all = objc_copyClassList(&n);
    const char *name = NULL;
    for (size_t p = 0; p < sizeof places / sizeof *places && !name; p++)
        for (unsigned i = 0; i < n && !name; i++) {
            const char *image = class_getImageName(all[i]);
            if (image && strstr(image, places[p]) && (has_method(all[i], s) || has_method(object_getClass(all[i]), s)))
                name = class_getName(all[i]);
        }
    free(all);
    return name;
}

int main(void) {
    for (size_t i = 0; i < sizeof kFrameworks / sizeof *kFrameworks; i++)
        if (!dlopen(kFrameworks[i], RTLD_NOW | RTLD_GLOBAL)) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    char kind[8], name[512];
    int missing = 0;
    while (scanf("%7s %511s", kind, name) == 2) {
        if (!strcmp(kind, "sym")) {
            if (dlsym(RTLD_DEFAULT, name[0] == '_' ? name + 1 : name)) { printf("sym %s\n", name); continue; }
        } else {
            const char *c = class_with(sel_registerName(name));
            if (c) { printf("sel %s %s\n", name, c); continue; }
        }
        fprintf(stderr, "missing: %s %s\n", kind, name);
        missing++;
    }
    return missing ? 1 : 0;
}
