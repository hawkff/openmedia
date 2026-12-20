#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, OMPlayerAction) {
    OMPlayerActionRead, OMPlayerActionPlayPause, OMPlayerActionPrevious, OMPlayerActionNext,
    OMPlayerActionSeekBack, OMPlayerActionSeekForward, OMPlayerActionSeekTo, OMPlayerActionShuffleOn, OMPlayerActionShuffleOff,
    OMPlayerActionRepeatOff, OMPlayerActionRepeatAll, OMPlayerActionRepeatOne
};

@interface OMPlayerBridge : NSObject
+ (nullable NSDictionary<NSString *, id> *)perform:(OMPlayerAction)action
                                               pid:(pid_t)pid
                                    previousTrack:(NSString *)previousTrack
                                         position:(double)position
                                        askAccess:(BOOL)askAccess
                                             error:(NSError **)error
    NS_SWIFT_NAME(perform(_:pid:previousTrack:position:askAccess:));
@end

NS_ASSUME_NONNULL_END
