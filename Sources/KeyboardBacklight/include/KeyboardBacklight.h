#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface OMKeyboardBacklight : NSObject
- (nullable NSNumber *)levelWithError:(NSError **)error NS_SWIFT_NAME(level());
- (BOOL)setLevel:(float)value error:(NSError **)error NS_SWIFT_NAME(setLevel(_:));
@end
NS_ASSUME_NONNULL_END
