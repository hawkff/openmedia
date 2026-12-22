#import "KeyboardBacklight.h"
#import <math.h>

@protocol OMKeyboardClient
- (id)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(uint64_t)keyboard;
- (BOOL)isBacklightSaturatedOnKeyboard:(uint64_t)keyboard;
- (float)brightnessForKeyboard:(uint64_t)keyboard;
- (BOOL)setBrightness:(float)value forKeyboard:(uint64_t)keyboard;
@end

@implementation OMKeyboardBacklight {
    NSObject<OMKeyboardClient> *_client;
    uint64_t _keyboard;
}

static void failure(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"OpenMedia.KeyboardBacklight" code:code
                                        userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (BOOL)connect:(NSError **)error {
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    if (os.majorVersion != 27 || os.minorVersion < 2) {
        failure(error, 1, @"Keyboard brightness requires macOS 27.2 or a later version of macOS 27.");
        return NO;
    }
    if (!_client) {
        NSBundle *bundle = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreBrightness.framework"];
        if ([bundle load]) _client = [[bundle classNamed:@"KeyboardBrightnessClient"] new];
    }
    if (![_client respondsToSelector:@selector(copyKeyboardBacklightIDs)] ||
        ![_client respondsToSelector:@selector(isKeyboardBuiltIn:)] ||
        ![_client respondsToSelector:@selector(isBacklightSaturatedOnKeyboard:)] ||
        ![_client respondsToSelector:@selector(brightnessForKeyboard:)] ||
        ![_client respondsToSelector:@selector(setBrightness:forKeyboard:)]) {
        failure(error, 2, @"The keyboard brightness service is unavailable.");
        return NO;
    }
    id ids = [_client copyKeyboardBacklightIDs];
    // The identifier differs between Macs, so ask which keyboard is built in.
    BOOL found = NO;
    if ([ids isKindOfClass:NSArray.class] || [ids isKindOfClass:NSSet.class]) {
        for (id keyboard in ids) {
            if (![keyboard isKindOfClass:NSNumber.class] || ![_client isKeyboardBuiltIn:[keyboard unsignedLongLongValue]]) continue;
            _keyboard = [keyboard unsignedLongLongValue];
            found = YES;
            break;
        }
    }
    if (!found) {
        failure(error, 3, @"No built-in keyboard with adjustable brightness was found.");
        return NO;
    }
    if ([_client isBacklightSaturatedOnKeyboard:_keyboard]) {
        failure(error, 4, @"macOS isn't letting keyboard brightness change right now. This can happen in bright light.");
        return NO;
    }
    return YES;
}

- (NSNumber *)levelWithError:(NSError **)error {
    if (![self connect:error]) return nil;
    float level = [_client brightnessForKeyboard:_keyboard];
    if (!isfinite(level) || level < 0 || level > 1) {
        failure(error, 5, @"The keyboard returned an invalid brightness level.");
        return nil;
    }
    return @(level);
}

- (BOOL)setLevel:(float)value error:(NSError **)error {
    if (!isfinite(value) || value < 0 || value > 1) {
        failure(error, 6, @"Brightness must be between zero and one.");
        return NO;
    }
    if (![self levelWithError:error]) return NO;
    if (![_client setBrightness:value forKeyboard:_keyboard]) {
        failure(error, 7, @"The keyboard did not accept the brightness change.");
        return NO;
    }
    return YES;
}
@end
