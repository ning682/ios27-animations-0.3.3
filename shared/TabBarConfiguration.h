#pragma once
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// These two compile-time seams are exclusively for the native Foundation harness.
// No environment/path override exists in a production build.
#if defined(CG27TB_TESTING)
#if !defined(CG27TB_TEST_CONFIGURATION_PATH) || !defined(CG27TB_TEST_DOMAIN)
#error Native tests must supply an isolated snapshot path and preferences domain.
#endif
static NSString *const CG27TBConfigurationPath = CG27TB_TEST_CONFIGURATION_PATH;
static NSString *const CG27TBDomain = CG27TB_TEST_DOMAIN;
#else
static NSString *const CG27TBConfigurationPath = @"/var/mobile/Library/Accessibility/iOS27Animations-tabbar.plist";
static NSString *const CG27TBDomain = @"com.ning.ios2627anims";
#endif
static NSString *const CG27TBChanged = @"com.ning.ios2627anims/changed";
static NSString *const CG27TBKey = @"TabBarEnabled";

static inline BOOL CG27TBFail(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"iOS27Animations.TabBarConfiguration"
        code:code userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

// Do not accept strings, arbitrary truthy objects, fractions, NaN, or infinity.
// On invalid input the decoder leaves the caller's value untouched.
static inline BOOL CG27TBDecodeBoolean(id value, BOOL *outValue) {
    if (![value isKindOfClass:NSNumber.class]) return NO;
    double number = [value doubleValue];
    if (!isfinite(number) || (number != 0.0 && number != 1.0)) return NO;
    if (outValue) *outValue = (number == 1.0);
    return YES;
}

static inline BOOL CG27TBTrustedOwner(uid_t owner) {
    return owner == 0 || owner == 501 || owner == geteuid();
}

static inline BOOL CG27TBDecodeSnapshot(NSData *data, BOOL *outValue) {
    if (!data.length || data.length > 4096) return NO;
    id envelope = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:NULL error:NULL];
    if (![envelope isKindOfClass:NSDictionary.class] || [envelope count] != 2) return NO;
    id schema = envelope[@"Schema"];
    if (![schema isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)schema) == CFBooleanGetTypeID() ||
        [schema doubleValue] != 1.0) return NO;
    return CG27TBDecodeBoolean(envelope[CG27TBKey], outValue);
}

// Consumer: one exact file, never cfprefsd, never Settings' plist or a cached ON.
// Do not open/stat the parent directory: the sandbox profile grants ONLY this file.
static inline BOOL CG27TBReadSnapshot(BOOL *outValue) {
    if (outValue) *outValue = NO;
    int fd = open(CG27TBConfigurationPath.fileSystemRepresentation,
                  O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return NO;
    struct stat status;
    // A trusted old inode may have link count zero after atomic replacement;
    // it is still a complete immutable snapshot. Reject extra hard links (>1).
    BOOL safe = fstat(fd, &status) == 0 && S_ISREG(status.st_mode) &&
        status.st_nlink <= 1 && CG27TBTrustedOwner(status.st_uid) &&
        !(status.st_mode & 0022) && status.st_size > 0 && status.st_size <= 4096;
    unsigned char bytes[4097];
    size_t length = 0;
    while (safe && length < sizeof(bytes)) {
        ssize_t count = read(fd, bytes + length, sizeof(bytes) - length);
        if (count < 0 && errno == EINTR) continue;
        if (count < 0) { safe = NO; break; }
        if (count == 0) break;
        length += (size_t)count;
    }
    close(fd);
    if (!safe || !length || length > 4096) return NO;
    BOOL enabled = NO;
    if (!CG27TBDecodeSnapshot([NSData dataWithBytes:bytes length:length], &enabled)) return NO;
    if (outValue) *outValue = enabled;
    return YES;
}

// realpath is essential for RootHide's actual jbroot (not a guessed /var/jb).
// Used only for locating libsandy and the trusted Settings publisher's own plist;
// it never supplies an alternative consumer snapshot path.
static inline NSString *CG27TBImageRoot(const void *anchor) {
    Dl_info image = {0};
    if (!dladdr(anchor, &image) || !image.dli_fname) return nil;
    char resolved[PATH_MAX] = {0};
    NSString *path = [NSString stringWithUTF8String:
        realpath(image.dli_fname, resolved) ?: image.dli_fname];
    for (NSString *marker in @[@"/Library/MobileSubstrate/DynamicLibraries/",
            @"/usr/lib/TweakInject/", @"/Library/PreferenceBundles/"]) {
        NSRange range = [path rangeOfString:marker options:NSBackwardsSearch];
        if (range.location != NSNotFound) return [path substringToIndex:range.location];
    }
    return nil;
}

// Call on EVERY runtime reload, before CG27TBReadSnapshot, even after a failed grant.
// No hard link-time dependency: an already loaded libSandy/shim takes precedence.
static inline int CG27TBAcquireReadAccess(void) {
    typedef int (*ApplyProfile)(const char *);
    static ApplyProfile apply;
    static void *handle;
    @synchronized (NSBundle.class) {
        if (!apply) apply = (ApplyProfile)dlsym(RTLD_DEFAULT, "libSandy_applyProfile");
        if (!apply) {
            NSString *root = CG27TBImageRoot((const void *)&CG27TBAcquireReadAccess);
            if (!handle && root) {
                NSString *library = [root stringByAppendingString:@"/usr/lib/libsandy.dylib"];
                handle = dlopen(library.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
            }
            if (!handle) handle = dlopen("/usr/lib/libsandy.dylib", RTLD_NOW | RTLD_LOCAL);
            if (handle) apply = (ApplyProfile)dlsym(handle, "libSandy_applyProfile");
        }
        return apply ? apply("TabBar_ReadConfig") : -1;
    }
}

static inline BOOL CG27TBIsPublisher(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"];
}

// Publisher only. Keep the directory pinned, never follow a target/temp symlink,
// and finish data + 0644 permissions BEFORE the atomic same-directory rename.
static inline BOOL CG27TBWriteSnapshot(BOOL enabled, NSError **error) {
    NSString *parent = CG27TBConfigurationPath.stringByDeletingLastPathComponent;
    NSString *leaf = CG27TBConfigurationPath.lastPathComponent;
    if (mkdir(parent.fileSystemRepresentation, 0755) != 0 && errno != EEXIST)
        return CG27TBFail(error, errno, @"cannot-create-snapshot-directory");
    int directory = open(parent.fileSystemRepresentation,
                         O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (directory < 0) return CG27TBFail(error, errno, @"unsafe-or-unavailable-snapshot-directory");
    struct stat status;
    if (fstat(directory, &status) != 0 || !S_ISDIR(status.st_mode) ||
        !CG27TBTrustedOwner(status.st_uid) || (status.st_mode & 0022)) {
        close(directory);
        return CG27TBFail(error, 1, @"unsafe-snapshot-directory");
    }
    int existing = fstatat(directory, leaf.fileSystemRepresentation, &status, AT_SYMLINK_NOFOLLOW);
    if ((existing != 0 && errno != ENOENT) ||
        (existing == 0 && (!S_ISREG(status.st_mode) || status.st_nlink != 1 ||
                          !CG27TBTrustedOwner(status.st_uid)))) {
        close(directory);
        return CG27TBFail(error, 2, @"unsafe-snapshot-target");
    }
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:
        @{@"Schema":@1, CG27TBKey:@(enabled)} format:NSPropertyListBinaryFormat_v1_0
        options:0 error:error];
    if (!data) { close(directory); return NO; }
    NSString *temporary = [NSString stringWithFormat:@".%@.%@.tmp", leaf, NSUUID.UUID.UUIDString];
    int fd = openat(directory, temporary.fileSystemRepresentation,
                    O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        int failure = errno;
        close(directory);
        return CG27TBFail(error, failure, @"cannot-create-snapshot-temporary");
    }
    int failure = 0;
    const unsigned char *bytes = data.bytes;
    size_t offset = 0;
    while (offset < data.length) {
        ssize_t count = write(fd, bytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { failure = count < 0 ? errno : EIO; break; }
        offset += (size_t)count;
    }
    if (!failure && fchmod(fd, 0644) != 0) failure = errno;
    if (!failure && fsync(fd) != 0) failure = errno;
    if (close(fd) != 0 && !failure) failure = errno;
    if (!failure && renameat(directory, temporary.fileSystemRepresentation,
                             directory, leaf.fileSystemRepresentation) != 0) failure = errno;
    if (failure) {
        unlinkat(directory, temporary.fileSystemRepresentation, 0);
        close(directory);
        return CG27TBFail(error, failure, @"cannot-commit-snapshot");
    }
    // Atomicity is guaranteed by renameat; directory fsync is best effort on iOS.
    (void)fsync(directory);
    close(directory);
    return YES;
}

static inline BOOL CG27TBPublishValue(BOOL enabled, NSError **error) {
    if (error) *error = nil;
    if (!CG27TBIsPublisher()) return CG27TBFail(error, 3, @"publisher-not-authorized");
    if (!CG27TBWriteSnapshot(enabled, error)) return NO;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)CG27TBChanged, NULL, NULL, YES);
    return YES;
}

// Settings only: RootHide's saved plist is relative to the resolved prefs image.
// A malformed persisted plist/value is an error, not a fallback to a stale cache.
static inline BOOL CG27TBSavedValueFromImage(id *outValue, NSError **error) {
    NSString *root = CG27TBImageRoot((const void *)&CG27TBSavedValueFromImage);
    if (!root) return YES;
    NSString *path = [root stringByAppendingFormat:
        @"/var/mobile/Library/Preferences/%@.plist", CG27TBDomain];
    struct stat status;
    if (lstat(path.fileSystemRepresentation, &status) != 0) {
        if (errno == ENOENT) return YES;
        return CG27TBFail(error, errno, @"saved-preferences-unavailable");
    }
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:error];
    if (!data) return NO;
    id dictionary = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:NULL error:error];
    if (![dictionary isKindOfClass:NSDictionary.class])
        return CG27TBFail(error, 4, @"invalid-saved-preferences");
    if (outValue) *outValue = dictionary[CG27TBKey];
    return YES;
}

// Used on Settings reconstruction/viewWillAppear. Missing saved key means default NO.
// Cross-App consumers cannot reach CFPreferences through either consumer API.
static inline BOOL CG27TBPublishSavedPreference(NSError **error) {
    if (error) *error = nil;
    if (!CG27TBIsPublisher()) return CG27TBFail(error, 3, @"publisher-not-authorized");
    if (!CFPreferencesAppSynchronize((__bridge CFStringRef)CG27TBDomain))
        return CG27TBFail(error, 5, @"saved-preferences-synchronize-failed");
    id value = nil;
    if (!CG27TBSavedValueFromImage(&value, error)) return NO;
    if (!value) value = CFBridgingRelease(CFPreferencesCopyAppValue(
        (__bridge CFStringRef)CG27TBKey, (__bridge CFStringRef)CG27TBDomain));
    BOOL enabled = NO;
    if (value && !CG27TBDecodeBoolean(value, &enabled))
        return CG27TBFail(error, 6, @"invalid-saved-tabbar-value");
    BOOL published = NO;
    if (CG27TBReadSnapshot(&published) && published == enabled) return YES;
    return CG27TBPublishValue(enabled, error);
}
