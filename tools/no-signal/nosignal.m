// A test aid, never part of any app: put into a simulator's copy of an app, it makes every request fail as a
// phone with no signal would, switched by a notice (`notifyutil -p nosignal.on` / `nosignal.off`).
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <notify.h>
static volatile BOOL gOffline;
@interface NoSignalProtocol : NSURLProtocol
@end
@implementation NoSignalProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)r {
    if (!gOffline) return NO;
    NSString *s = r.URL.scheme.lowercaseString;
    return [s isEqualToString:@"http"] || [s isEqualToString:@"https"];
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
    NSLog(@"[nosignal] refused %@ %@%@", self.request.HTTPMethod, self.request.URL.host, self.request.URL.path);
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
}
- (void)stopLoading {}
@end
__attribute__((constructor)) static void nosignal_start(void) {
    gOffline = getenv("NOSIGNAL") != NULL;
    [NSURLProtocol registerClass:NoSignalProtocol.class];
    Class k = object_getClass(NSURLSessionConfiguration.ephemeralSessionConfiguration);
    SEL sel = @selector(protocolClasses);
    Method m = class_getInstanceMethod(k, sel);
    NSArray *(*was)(id, SEL) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^NSArray *(id me) {
        NSMutableArray *a = [NSMutableArray arrayWithArray:was(me, sel) ?: @[]];
        if ([a containsObject:NoSignalProtocol.class]) return a;
        NSUInteger at = 0;   // after the app's own, before the system's
        for (Class c in a) { if ([NSStringFromClass(c) hasPrefix:@"_NS"]) break; at++; }
        [a insertObject:NoSignalProtocol.class atIndex:at];
        return a;
    }));
    int t1, t2;
    notify_register_dispatch("nosignal.on", &t1, dispatch_get_global_queue(0, 0), ^(int t) { gOffline = YES; NSLog(@"[nosignal] no signal"); });
    notify_register_dispatch("nosignal.off", &t2, dispatch_get_global_queue(0, 0), ^(int t) { gOffline = NO; NSLog(@"[nosignal] signal back"); });
    NSLog(@"[nosignal] ready, %@", gOffline ? @"no signal" : @"signal");
}
