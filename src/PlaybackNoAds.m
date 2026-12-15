#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/machine.h>
#import <dispatch/dispatch.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "SampleBytes.h"

// Experimental, sample-specific, in-process query override. No SDK callbacks,
// storage writes, inline code patches, private entitlements or network requests.
static void IBLog(NSString *message) {
    NSLog(@"[iBoxPlaybackNoAds] %@", message);
}

static int IBAllowPlayback(id receiver, SEL selector, id key, id now) {
    (void)receiver; (void)selector; (void)key; (void)now;
    return 1;
}

// Only accept an owned class method: never mutate a superclass's method.
static Method IBOwnedMethod(Class cls, SEL selector) {
    if (!cls || !selector) return NULL;
    unsigned int count = 0;
    Method result = NULL;
    Method *list = class_copyMethodList(object_getClass(cls), &count);
    for (unsigned int i = 0; i < count; ++i) {
        if (sel_isEqual(method_getName(list[i]), selector)) {
            result = list[i];
            break;
        }
    }
    free(list);
    return result;
}

static BOOL IBInstallMethod(Class cls, SEL selector, const char *encoding,
                            IMP expected, IMP replacement) {
    Method method = IBOwnedMethod(cls, selector);
    if (!method || !encoding || !expected || !replacement) return NO;
    const char *actual = method_getTypeEncoding(method);
    if (!actual || strcmp(actual, encoding) != 0) return NO;
    IMP current = method_getImplementation(method);
    if (current == replacement) return YES;
    if (current != expected) return NO;
    method_setImplementation(method, replacement);
    return method_getImplementation(method) == replacement;
}

static const unsigned char kSampleUUID[16] = {
    0xc2,0x12,0x02,0xf0,0x64,0x8d,0x32,0x27,
    0x82,0x7f,0x1c,0xac,0xb2,0x08,0xcb,0x6b
};

static BOOL IBMatchesSample(const struct mach_header_64 *header) {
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
            uuidMatches = memcmp(uuid->uuid, kSampleUUID, sizeof(kSampleUUID)) == 0;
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

#ifndef IB_TESTING
static void IBStart(void) {
    const struct mach_header_64 *main = (const void *)_dyld_get_image_header(0);
    if (!IBMatchesSample(main)) {
        IBLog(@"SKIPPED: executable UUID/architecture mismatch. No hook installed.");
        return;
    }
    uintptr_t address = (uintptr_t)main + 0x89c4;
    if (memcmp((const void *)address, kExpectedMethod, sizeof(kExpectedMethod)) != 0) {
        IBLog(@"SKIPPED: original method bytes differ. No hook installed.");
        return;
    }
    SEL selector = sel_registerName("getKey1:now:");
    IMP expected = (IMP)address;
    unsigned int count = 0;
    Class *list = objc_copyClassList(&count);
    Class candidate = Nil;
    unsigned int matches = 0;
    for (unsigned int i = 0; i < count; ++i) {
        Method method = IBOwnedMethod(list[i], selector);
        if (method && method_getImplementation(method) == expected &&
            strcmp(method_getTypeEncoding(method), "i32@0:8@16@24") == 0) {
            candidate = list[i];
            ++matches;
        }
    }
    free(list);
    if (matches != 1) {
        IBLog(@"SKIPPED: expected one matching class method. No hook installed.");
        return;
    }
    if (IBInstallMethod(candidate, selector, "i32@0:8@16@24", expected,
                        (IMP)IBAllowPlayback)) {
        IBLog(@"INSTALLED: getKey1:now: query override. Playback still needs testing.");
    } else {
        IBLog(@"SKIPPED: method validation failed. No hook installed.");
    }
}

__attribute__((constructor))
static void IBInitialize(void) {
    // Once on the main queue, after image initialization, before user interaction.
    dispatch_async(dispatch_get_main_queue(), ^{ @autoreleasepool { IBStart(); } });
}
#endif
