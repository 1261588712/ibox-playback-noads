#define IB_TESTING 1
#import "../src/PlaybackNoAds.m"
#include <assert.h>

@interface IBFixture : NSObject
+ (int)getKey1:(id)key now:(id)now;
@end
@implementation IBFixture
+ (int)getKey1:(id)key now:(id)now {
    (void)key; (void)now;
    return -7;
}
@end
@interface IBChild : IBFixture @end
@implementation IBChild @end

static int IBOther(id receiver, SEL selector, id key, id now) {
    (void)receiver; (void)selector; (void)key; (void)now;
    return 2;
}

int main(void) {
    @autoreleasepool {
        // The production identity parser is tested with an in-memory Mach-O fixture.
        struct {
            struct mach_header_64 header;
            struct uuid_command uuid;
            struct segment_command_64 text;
        } image = {0};
        image.header.magic = MH_MAGIC_64;
        image.header.cputype = CPU_TYPE_ARM64;
        image.header.filetype = MH_EXECUTE;
        image.header.ncmds = 2;
        image.header.sizeofcmds = sizeof(image.uuid) + sizeof(image.text);
        image.uuid.cmd = LC_UUID;
        image.uuid.cmdsize = sizeof(image.uuid);
        memcpy(image.uuid.uuid, kSampleUUID, sizeof(kSampleUUID));
        image.text.cmd = LC_SEGMENT_64;
        image.text.cmdsize = sizeof(image.text);
        memcpy(image.text.segname, "__TEXT", 7);
        image.text.vmaddr = UINT64_C(0x100000000);
        image.text.vmsize = 0x10000;
        assert(!IBMatchesSample(NULL));
        assert(IBMatchesSample(&image.header));
        image.uuid.uuid[0] ^= 1;
        assert(!IBMatchesSample(&image.header));
        image.uuid.uuid[0] ^= 1;
        image.header.cputype = CPU_TYPE_X86_64;
        assert(!IBMatchesSample(&image.header));
        image.header.cputype = CPU_TYPE_ARM64;
        image.text.vmsize = 0x89c4;
        assert(!IBMatchesSample(&image.header));
        image.text.vmsize = 0x10000;
        image.uuid.cmdsize = 0;
        assert(!IBMatchesSample(&image.header));
        image.uuid.cmdsize = sizeof(image.uuid);
        assert(IBMatchesSample(&image.header));

        Class cls = [IBFixture class];
        SEL selector = @selector(getKey1:now:);
        Method method = IBOwnedMethod(cls, selector);
        assert(method);
        IMP original = method_getImplementation(method);
        const char *encoding = method_getTypeEncoding(method);
        assert(strcmp(encoding, "i32@0:8@16@24") == 0);
        assert([IBFixture getKey1:nil now:nil] == -7);
        assert(!IBOwnedMethod([IBChild class], selector));
        assert(!IBInstallMethod(Nil, selector, encoding, original, (IMP)IBAllowPlayback));
        assert(!IBInstallMethod(cls, selector, "v16@0:8", original, (IMP)IBAllowPlayback));
        assert(!IBInstallMethod(cls, selector, encoding, (IMP)IBOther, (IMP)IBAllowPlayback));
        assert([IBFixture getKey1:nil now:nil] == -7);
        assert(IBInstallMethod(cls, selector, encoding, original, (IMP)IBAllowPlayback));
        assert([IBFixture getKey1:nil now:nil] == 1);
        assert(IBInstallMethod(cls, selector, encoding, original, (IMP)IBAllowPlayback));
        method_setImplementation(method, original);
        assert([IBFixture getKey1:nil now:nil] == -7);
        IBLog(@"identity guards + native hook tests PASS");
    }
    return 0;
}
