#import "Bridge.h"
#import <dlfcn.h>
#import <stdlib.h>
#import <unistd.h>

static char kNGResourceAnchor;

static NSBundle *NGLoadValidResourceBundle(NSString *path) {
    if (!path.length) return nil;
    NSString *metallib = [path stringByAppendingPathComponent:@"default.metallib"];
    if (![NSFileManager.defaultManager fileExistsAtPath:metallib]) return nil;
    return [NSBundle bundleWithPath:path];
}

NSBundle *NGBundleResources(void) {
#ifdef NG_TESTING
    NSString *test = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"TheseusSwitchResources.bundle"];
    if ([NSFileManager.defaultManager fileExistsAtPath:test]) return [NSBundle bundleWithPath:test];
#endif
    static NSBundle *cached;
    if (cached) return cached;
    NSArray<NSString *> *relatives = @[
        @"Library/Application Support/iOS27Animations/TheseusSwitchResources.bundle",
        @"Library/Application Support/iOS27Animations/TabBarResources.bundle"
    ];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    Dl_info info = {0};
    if (dladdr(&kNGResourceAnchor, &info) && info.dli_fname) {
        char resolved[PATH_MAX] = {0};
        const char *raw = realpath(info.dli_fname, resolved) ?: info.dli_fname;
        NSString *path = [NSString stringWithUTF8String:raw];
        for (NSString *suffix in @[@"/Library/MobileSubstrate/DynamicLibraries/iOS2627Anims.dylib",
                                   @"/usr/lib/TweakInject/iOS2627Anims.dylib"]) {
            if ([path hasSuffix:suffix]) {
                NSString *prefix = [path substringToIndex:path.length - suffix.length];
                for (NSString *rel in relatives) [candidates addObject:[prefix stringByAppendingPathComponent:rel]];
            }
        }
        NSString *dir = path.stringByDeletingLastPathComponent;
        [candidates addObject:[dir stringByAppendingPathComponent:@"TheseusSwitchResources.bundle"]];
        [candidates addObject:[dir stringByAppendingPathComponent:@"TabBarResources.bundle"]];
    }
    const char *(*resolveJBRoot)(const char *) = (const char *(*)(const char *))dlsym(RTLD_DEFAULT, "jbroot");
    if (resolveJBRoot) {
        for (NSString *rel in relatives) {
            NSString *absRel = [@"/" stringByAppendingString:rel];
            const char *translated = resolveJBRoot(absRel.UTF8String);
            if (translated && translated[0]) [candidates addObject:[NSString stringWithUTF8String:translated]];
        }
    }
    for (NSString *rel in relatives) {
        [candidates addObject:[@"/var/jb" stringByAppendingPathComponent:rel]];
        [candidates addObject:[@"/" stringByAppendingString:rel]];
    }
    for (NSString *path in candidates) {
        NSBundle *bundle = NGLoadValidResourceBundle(path);
        if (bundle) {
            cached = bundle;
            return bundle;
        }
    }
    return nil;
}


