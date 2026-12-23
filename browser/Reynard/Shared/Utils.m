//
//  Utils.m
//  Reynard
//
//  Created by Minh Ton on 12/4/26.
//

// https://github.com/AngelAuraMC/Amethyst-iOS/blob/ed267f52dafa24219f1166c542294b0e682ebc64/Natives/utils.m
// https://github.com/AngelAuraMC/Amethyst-iOS/blob/00678b07a192ef5c79f8c4a2e4cecf1d7406c8c5/Natives/SurfaceViewController.m
// https://github.com/opa334/TrollStore/blob/88424f683b2a08f34a3f88985f790f97d84ce1df/Shared/TSUtil.m

#import "Utils.h"

#include <string.h>
#include <errno.h>
#include <sys/types.h>
#import <spawn.h>
#import <sys/wait.h>

@interface NSObject (ReynardAppLink)
+ (void)getAppLinkWithURL:(NSURL *)url completionHandler:(void (^)(id link, NSError *error))completion;
@end

@interface NSObject (ReynardAppProxy)
+ (id)applicationProxyForIdentifier:(NSString *)bundleID;
@end

@interface UIImage (ReynardAppIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID format:(int)format scale:(CGFloat)scale;
@end

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1

extern char **environ;

CFTypeRef SecTaskCopyValueForEntitlement(void *task, NSString *entitlement, CFErrorRef _Nullable *error);
void *SecTaskCreateFromSelf(CFAllocatorRef allocator);

extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t * __restrict attr, uid_t persona, uint32_t flags);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t * __restrict attr, uid_t uid);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t * __restrict attr, uid_t gid);

BOOL getEntitlementValue(NSString *key) {
    void *secTask = SecTaskCreateFromSelf(NULL);
    if (!secTask) return NO;
    
    CFTypeRef value = SecTaskCopyValueForEntitlement(secTask, key, nil);
    CFRelease(secTask);
    if (!value) return NO;
    
    BOOL hasValue = ![(__bridge id)value isKindOfClass:NSNumber.class] || [(__bridge NSNumber *)value boolValue];
    CFRelease(value);
    return hasValue;
}

int spawnRoot(NSString *path, NSArray<NSString *> *args) {
    NSMutableArray<NSString *> *arguments = args.mutableCopy ?: [NSMutableArray new];
    [arguments insertObject:path atIndex:0];
    
    NSUInteger argCount = arguments.count;
    char **argv = calloc(argCount + 1, sizeof(char *));
    for (NSUInteger index = 0; index < argCount; index++) {
        argv[index] = strdup(arguments[index].UTF8String);
    }
    
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
#if !TARGET_OS_SIMULATOR
    // The simulator has no personas: there the tool runs as the app's user.
    posix_spawnattr_set_persona_np(&attributes, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attributes, 0);
    posix_spawnattr_set_persona_gid_np(&attributes, 0);
#endif
    // Its own process group: TrollStore's installer closes Reynard on an update and must not end with it.
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attributes, 0);
    
    pid_t taskPID = 0;
#if TARGET_OS_SIMULATOR
    // Simulator binaries abort in dyld_sim without the simulator's environment.
    char **environment = environ;
#else
    char **environment = NULL;
#endif
    int spawnError = posix_spawn(&taskPID, path.fileSystemRepresentation, NULL, &attributes, argv, environment);
    
    posix_spawnattr_destroy(&attributes);
    for (NSUInteger index = 0; index < argCount; index++) free(argv[index]);
    free(argv);
    
    if (spawnError != 0) return spawnError;
    
    int status = 0;
    do {
        if (waitpid(taskPID, &status, 0) == -1) {
            if (errno == EINTR) continue;
            return errno;
        }
    } while (!WIFEXITED(status) && !WIFSIGNALED(status));
    
    // A killed tool has no exit status: report it as a failure, like a shell does (128 + signal).
    return WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
}

NSString *trollStoreHelperPath(void) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    if (![proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)]) return nil;
    for (NSString *bundleID in @[@"com.opa334.TrollStore", @"com.opa334.TrollStoreLite"]) {
        NSURL *bundleURL = nil;
        @try {
            id url = [[proxyClass applicationProxyForIdentifier:bundleID] valueForKey:@"bundleURL"];
            if ([url isKindOfClass:NSURL.class]) bundleURL = url;
        } @catch (NSException *exception) {}
        NSString *helper = [bundleURL.path stringByAppendingPathComponent:@"trollstorehelper"];
        if (helper && [NSFileManager.defaultManager isExecutableFileAtPath:helper]) return helper;
    }
    return nil;
}

void appLinkTargetName(NSURL *url, void (^completion)(NSString * _Nullable name, NSString * _Nullable bundleID)) {
    Class appLink = NSClassFromString(@"LSAppLink");
    if (![appLink respondsToSelector:@selector(getAppLinkWithURL:completionHandler:)]) {
        completion(nil, nil);
        return;
    }
    [appLink getAppLinkWithURL:url completionHandler:^(id link, NSError *error) {
        NSString *name = nil, *bundleID = nil;
        @try {
            id proxy = [link valueForKey:@"targetApplicationProxy"];
            id name_ = [proxy valueForKey:@"localizedName"], bundle_ = [proxy valueForKey:@"bundleIdentifier"];
            if ([name_ isKindOfClass:NSString.class]) name = name_;
            if ([bundle_ isKindOfClass:NSString.class]) bundleID = bundle_;
        } @catch (NSException *exception) {}
        dispatch_async(dispatch_get_main_queue(), ^{ completion(name, bundleID); });
    }];
}

UIImage *appIconImage(NSString *bundleID) {
    if (![UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) return nil;
    return [UIImage _applicationIconImageForBundleIdentifier:bundleID format:2 scale:UIScreen.mainScreen.scale];
}
