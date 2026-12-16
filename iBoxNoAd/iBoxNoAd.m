// iBoxNoAd.m
// iBox 2.5.1 (com.super.tvbox) 激励视频解锁绕过 dylib
//
// 原理：
//   iBox 的各个控制器（AdRemovalViewController / VideoViewController /
//   PlayerViewController / ReadAdsViewCotroller / MusicAdsViewCotroller /
//   BookAdsViewCotroller 等）都是 BazyAdxRewardedAd 的 delegate，实现
//   BazyAdxRewardedAdDelegate：
//       - rewardedAdDidLoad:
//       - rewardedAdDidReward:
//       - rewardedAdDidClose
//       - rewardedAdDidFailToLoad:error:
//   本 dylib hook BazyAdxRewardedAd 的
//       - fetchRewardedAd                         （不真正拉广告，直接回调已加载）
//       - showFromRootViewController:options:     （不播放，直接回调看过+关闭）
//       - isAdReady                               （恒为 YES）
//   控制器收到 rewardedAdDidReward: 后会走它原本的解锁逻辑（记本地状态、
//   上报接口、去广告页的观看次数 +1 等），效果与看完广告一致。
//   同时把 BazyAdxInterstitialAd 的插屏广告也停掉（不加载/不展示）。
//
// 编译：见同目录 build.sh / Makefile / .github/workflows/build.yml

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <stdarg.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import "SampleBytes.h"

#pragma mark - Logging

static NSString *IBLogPath(void) {
    static NSString *path = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        if (dir.length == 0) dir = NSTemporaryDirectory();
        path = [dir stringByAppendingPathComponent:@"ibox_noad.log"];
    });
    return path;
}

static void IBLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    NSLog(@"[iBoxNoAd] %@", msg);

    @synchronized(@"iBoxNoAdLog") {
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSString *path = IBLogPath();
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [fm createFileAtPath:path contents:nil attributes:nil];
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (fh) {
            @try {
                [fh seekToEndOfFile];
                [fh writeData:data];
            } @catch (NSException *e) {
            }
            [fh closeFile];
        }
    }
}

#pragma mark - build switches (v2)

// v2：不再劫持 getKey1:now:（它会导致跳过广告解锁流程，播放代理拿不到 key，播放 0KB/s）。
// 改为完整走 App 自己的激励广告回调：BazyAdx 层模拟“已加载/已看完/已关闭”，
// 让控制器自己写 key / MMKV / 上报，再继续播放。
#define IB_BUILD_TAG @"v2"
#define IB_BAZYADX_HOOKS 1
#define IB_KEY_BYPASS 0

// 同一个 delegate 在收到一次奖励后的冷却时间：期间忽略它自己触发的预加载 didLoad，
// 防止 rewardedAdDidReward -> fetchRewardedAd -> didLoad -> show -> reward 死循环。
#define IB_REWARD_COOLDOWN 2.0

#pragma mark - objc helpers

static id IBGet(id target, NSString *selName) {
    if (!target) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (NSException *e) {
        IBLog(@"EXC -[%@ %@]: %@", NSStringFromClass([target class]), selName, e.reason);
        return nil;
    }
}

static void IBCall0(id target, NSString *selName) {
    if (!target) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    @try {
        ((void (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (NSException *e) {
        IBLog(@"EXC -[%@ %@]: %@", NSStringFromClass([target class]), selName, e.reason);
    }
}

static void IBCall1(id target, NSString *selName, id arg) {
    if (!target) return;
    SEL sel = NSSelectorFromString(selName);
    if (![target respondsToSelector:sel]) return;
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, arg);
    } @catch (NSException *e) {
        IBLog(@"EXC -[%@ %@]: %@", NSStringFromClass([target class]), selName, e.reason);
    }
}

static BOOL IBHookMethod(Class cls, NSString *selName, IMP replacement) {
    if (!cls) return NO;
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        IBLog(@"missing -[%@ %@]", NSStringFromClass(cls), selName);
        return NO;
    }
    method_setImplementation(m, replacement);
    IBLog(@"hooked -[%@ %@]", NSStringFromClass(cls), selName);
    return YES;
}

#pragma mark - BazyAdxRewardedAd hooks

static const void *kIBDelegateRewardKey = &kIBDelegateRewardKey;

static NSTimeInterval IBDelegateLastReward(id delegate) {
    if (!delegate) return 0;
    NSNumber *n = objc_getAssociatedObject(delegate, kIBDelegateRewardKey);
    return n ? n.doubleValue : 0;
}

static void IBMarkDelegateReward(id delegate) {
    if (!delegate) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    objc_setAssociatedObject(delegate, kIBDelegateRewardKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL IBDelegateInCooldown(id delegate) {
    NSTimeInterval last = IBDelegateLastReward(delegate);
    if (last <= 0) return NO;
    return ([[NSDate date] timeIntervalSince1970] - last) < IB_REWARD_COOLDOWN;
}

// 不真正请求广告，稍后直接告诉 delegate “广告已加载”。
static void IBHooked_fetchRewardedAd(id self, SEL _cmd) {
    IBLog(@"fetchRewardedAd intercepted (class=%@)", NSStringFromClass([self class]));
    id ad = self;

    static const void *kIBDidLoadKey = &kIBDidLoadKey;
    if (objc_getAssociatedObject(ad, kIBDidLoadKey)) {
        IBLog(@"didLoad already scheduled for this ad, skip");
        return;
    }
    objc_setAssociatedObject(ad, kIBDidLoadKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id delegate = IBGet(ad, @"delegate");
        if (IBDelegateInCooldown(delegate)) {
            IBLog(@"skip didLoad: delegate %@ just rewarded (anti-loop)",
                  delegate ? NSStringFromClass([delegate class]) : @"(nil)");
            return;
        }
        IBLog(@"-> rewardedAdDidLoad: delegate=%@", delegate ? NSStringFromClass([delegate class]) : @"(nil)");
        IBCall1(delegate, @"rewardedAdDidLoad:", ad);
    });
}

// 不播放广告，直接回调“已获得奖励”“关闭”。控制器随后执行自己的解锁逻辑。
static void IBHooked_showRewarded(id self, SEL _cmd, id rootVC, id options) {
    IBLog(@"showFromRootViewController:options: intercepted (class=%@ rootVC=%@)",
          NSStringFromClass([self class]), rootVC ? NSStringFromClass([rootVC class]) : @"(nil)");
    id ad = self;

    id delegate0 = IBGet(ad, @"delegate");
    if (IBDelegateInCooldown(delegate0)) {
        IBLog(@"skip show: delegate %@ just rewarded (anti-loop)",
              delegate0 ? NSStringFromClass([delegate0 class]) : @"(nil)");
        return;
    }

    // 同一个 ad 对象 1 秒内只触发一次奖励，避免 fetch/didLoad/show 时序造成重复回调。
    static const void *kIBRewardFireKey = &kIBRewardFireKey;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSNumber *last = objc_getAssociatedObject(ad, kIBRewardFireKey);
    if (last && now - last.doubleValue < 1.0) {
        IBLog(@"skip duplicate reward within 1s");
        return;
    }
    objc_setAssociatedObject(ad, kIBRewardFireKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id delegate = IBGet(ad, @"delegate");
        if (!delegate) {
            IBLog(@"delegate is nil, cannot fake reward");
            return;
        }
        if (IBDelegateInCooldown(delegate)) {
            IBLog(@"skip reward: delegate just rewarded (anti-loop)");
            return;
        }
        // 先打冷却标记：紧接着的 rewardedAdDidReward 里控制器常会再 fetch 一条广告，
        // 冷却能阻止那条 fetch 又被我们立刻 didLoad -> show -> reward。
        IBMarkDelegateReward(delegate);
        IBLog(@"-> fake rewardedAdDidReward: to %@", NSStringFromClass([delegate class]));
        IBCall1(delegate, @"rewardedAdDidReward:", ad);

        // 稍后再回调 close，保持真实 SDK 的事件顺序（reward 先于 close）。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            IBLog(@"-> fake rewardedAdDidClose to %@", NSStringFromClass([delegate class]));
            IBCall0(delegate, @"rewardedAdDidClose");
        });
    });
}

static BOOL IBHooked_rewardedIsAdReady(id self, SEL _cmd) {
    return YES;
}

// 预加载入口也停止，别在后台偷偷拉广告。
static void IBHooked_preloadReward(id self, SEL _cmd) {
    IBLog(@"BazyAdxPreloader fetchPreloadedRewardAd intercepted");
}

#pragma mark - BazyAdxInterstitialAd hooks (去掉插屏)

static void IBHooked_fetchInterstitial(id self, SEL _cmd) {
    IBLog(@"fetchInterstitialAd intercepted (class=%@)", NSStringFromClass([self class]));
}

static void IBHooked_showInterstitial(id self, SEL _cmd, id rootVC) {
    IBLog(@"interstitial showFromRootViewController: intercepted (class=%@)", NSStringFromClass([self class]));
    id ad = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id delegate = IBGet(ad, @"delegate");
        IBCall0(delegate, @"interstitialAdDidClose");
    });
}

static BOOL IBHooked_interstitialIsAdReady(id self, SEL _cmd) {
    return NO;
}

#pragma mark - getKey1:now: playback gate override（样本 C21202F0-648D-3227-827F-1CACB208CB6B）

// 00c09290 的播放校验会先调用 +[SomeClass getKey1:now:]（返回值 > 0 直接放行），
// 否则再检查本地 MMKV 的广告观看时间（结束 - 开始 > 4999ms）。
// 这里只把该查询方法替换为固定返回 1；不改文件、不写权益记录。
static int IBKeyAllow(id receiver, SEL selector, id key, id now) {
    (void)receiver; (void)selector; (void)key; (void)now;
    return 1;
}

// 只接受类自己声明的方法，不碰继承自父类的方法。
static Method IBOwnedClassMethod(Class cls, SEL selector) {
    if (!cls || !selector) return NULL;
    unsigned int count = 0;
    Method result = NULL;
    Method *list = class_copyMethodList(object_getClass(cls), &count);
    if (!list) return NULL;
    for (unsigned int i = 0; i < count; ++i) {
        if (sel_isEqual(method_getName(list[i]), selector)) {
            result = list[i];
            break;
        }
    }
    free(list);
    return result;
}

static const unsigned char kIBKeyUUID[16] = {
    0xc2, 0x12, 0x02, 0xf0, 0x64, 0x8d, 0x32, 0x27,
    0x82, 0x7f, 0x1c, 0xac, 0xb2, 0x08, 0xcb, 0x6b
};

static BOOL IBKeyMatchesSample(const struct mach_header_64 *header) {
    if (!header || header->magic != MH_MAGIC_64 ||
        header->cputype != CPU_TYPE_ARM64 || header->filetype != MH_EXECUTE)
        return NO;
    const unsigned char *cursor = (const unsigned char *)(header + 1);
    const unsigned char *end = cursor + header->sizeofcmds;
    BOOL uuidMatches = NO, methodInText = NO;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if ((size_t)(end - cursor) < sizeof(struct load_command)) return NO;
        const struct load_command *command = (const void *)cursor;
        if (command->cmdsize < sizeof(*command) ||
            command->cmdsize > (size_t)(end - cursor)) return NO;
        if (command->cmd == LC_UUID && command->cmdsize >= sizeof(struct uuid_command)) {
            const struct uuid_command *uuid = (const void *)cursor;
            uuidMatches = memcmp(uuid->uuid, kIBKeyUUID, sizeof(kIBKeyUUID)) == 0;
        }
        if (command->cmd == LC_SEGMENT_64 &&
            command->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *segment = (const void *)cursor;
            if (strncmp(segment->segname, "__TEXT", 16) == 0 &&
                segment->vmaddr == UINT64_C(0x100000000) &&
                segment->vmsize >= 0x89c4 + sizeof(kExpectedMethod))
                methodInText = YES;
        }
        cursor += command->cmdsize;
    }
    return uuidMatches && methodInText;
}

static void IBKeyStart(void) {
    static BOOL done = NO;
    if (done) return;

    const struct mach_header_64 *mainHeader = (const void *)_dyld_get_image_header(0);
    if (!IBKeyMatchesSample(mainHeader)) {
        IBLog(@"getKey1: SKIPPED (UUID/architecture mismatch)");
        done = YES;
        return;
    }
    uintptr_t address = (uintptr_t)mainHeader + 0x89c4;
    if (memcmp((const void *)address, kExpectedMethod, sizeof(kExpectedMethod)) != 0) {
        IBLog(@"getKey1: SKIPPED (original method bytes differ)");
        done = YES;
        return;
    }

    SEL selector = sel_registerName("getKey1:now:");
    IMP expected = (IMP)address;
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    Class candidate = Nil;
    Method candidateMethod = NULL;
    unsigned int matches = 0;
    for (unsigned int i = 0; i < count; ++i) {
        Method method = IBOwnedClassMethod(classes[i], selector);
        if (method && method_getImplementation(method) == expected &&
            method_getTypeEncoding(method) &&
            strcmp(method_getTypeEncoding(method), "i32@0:8@16@24") == 0) {
            candidate = classes[i];
            candidateMethod = method;
            ++matches;
        }
    }
    free(classes);

    if (matches != 1 || !candidate || !candidateMethod) {
        IBLog(@"getKey1: SKIPPED (expected 1 matching class method, found %u)", matches);
        done = YES;
        return;
    }
    method_setImplementation(candidateMethod, (IMP)IBKeyAllow);
    IBLog(@"getKey1: INSTALLED on %@", NSStringFromClass(candidate));
    done = YES;
}

#pragma mark - install

static void IBInstall(void) {
    static BOOL rewardedDone = NO;
    static BOOL interstitialDone = NO;

#if IB_BAZYADX_HOOKS
    if (!rewardedDone) {
        Class c = objc_getClass("BazyAdxRewardedAd");
        if (c) {
            BOOL any = NO;
            any |= IBHookMethod(c, @"fetchRewardedAd", (IMP)IBHooked_fetchRewardedAd);
            any |= IBHookMethod(c, @"showFromRootViewController:options:", (IMP)IBHooked_showRewarded);
            any |= IBHookMethod(c, @"isAdReady", (IMP)IBHooked_rewardedIsAdReady);
            if (any) rewardedDone = YES;
        } else {
            IBLog(@"BazyAdxRewardedAd not found yet");
        }
    }

    if (!interstitialDone) {
        Class c = objc_getClass("BazyAdxInterstitialAd");
        if (c) {
            IBHookMethod(c, @"fetchInterstitialAd", (IMP)IBHooked_fetchInterstitial);
            IBHookMethod(c, @"showFromRootViewController:", (IMP)IBHooked_showInterstitial);
            IBHookMethod(c, @"isAdReady", (IMP)IBHooked_interstitialIsAdReady);
            interstitialDone = YES;
        } else {
            IBLog(@"BazyAdxInterstitialAd not found yet");
        }
    }

    Class pre = objc_getClass("BazyAdxPreloader");
    if (pre) {
        static BOOL preloaderDone = NO;
        if (!preloaderDone) {
            IBHookMethod(pre, @"fetchPreloadedRewardAd", (IMP)IBHooked_preloadReward);
            preloaderDone = YES;
        }
    }
#endif // IB_BAZYADX_HOOKS

#if IB_KEY_BYPASS
    IBKeyStart();
#endif
}

__attribute__((constructor))
static void IBLibInit(void) {
    IBLog(@"loaded %@ into %@ (%@) %@", IB_BUILD_TAG, [[NSBundle mainBundle] bundleIdentifier],
          [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"], @"iOS");
    IBInstall();

    // 某些类如果晚于 constructor 注册，再做几次补装。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IBInstall();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IBInstall();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IBInstall();
    });

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        IBInstall();
    }];
}
