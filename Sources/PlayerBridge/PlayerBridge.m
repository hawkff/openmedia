#import "PlayerBridge.h"
#import <ScriptingBridge/ScriptingBridge.h>
#import <math.h>

// Scripting Bridge generates these methods from the running player's dictionary.
@protocol OMTrack
- (NSString *)name;
- (NSString *)artist;
- (NSString *)album;
- (NSString *)artworkUrl;
- (NSString *)persistentID;  // Music
- (NSString *)id;            // Spotify
- (SBElementArray *)artworks;
- (NSData *)rawData;
@end

@protocol OMPlayer
- (OSType)playerState;
- (SBObject<OMTrack> *)currentTrack;
- (void)playpause;
- (void)previousTrack;
- (void)nextTrack;
@end

@interface OMPlayerBridge () <SBApplicationDelegate>
@property(nonatomic, strong) NSError *failure;
@end

static OSStatus playbackOption(SBApplication<OMPlayer> *app, OMPlayerBridge *delegate, OMPlayerAction action,
                               NSString *expectedTrack, double target) {
    if (action < OMPlayerActionSeekBack || action > OMPlayerActionRepeatOne) return errAEEventNotHandled;
    BOOL music = [app respondsToSelector:NSSelectorFromString(@"setSongRepeat:")];
    if (action == OMPlayerActionSeekBack || action == OMPlayerActionSeekForward || action == OMPlayerActionSeekTo) {
        SBObject<OMTrack> *track = [app.currentTrack get];
        NSString *identifier = music ? track.persistentID : [track id];
        if (delegate.failure || !identifier.length || ![identifier isEqualToString:expectedTrack]) return errAENoSuchObject;
        NSNumber *length = [track valueForKey:@"duration"];
        NSNumber *position = [app valueForKey:@"playerPosition"];
        double duration = length.doubleValue / (music ? 1 : 1000);
        if (delegate.failure || !position || !isfinite(duration) || duration <= 0 ||
            !isfinite(position.doubleValue) || position.doubleValue < 0) return errAEEventNotHandled;
        if (action != OMPlayerActionSeekTo) target = position.doubleValue + (action == OMPlayerActionSeekForward ? 15 : -15);
        if (!isfinite(target)) return errAEEventNotHandled;
        SBObject<OMTrack> *current = [app.currentTrack get];
        NSString *currentID = music ? current.persistentID : [current id];
        if (delegate.failure || ![currentID isEqualToString:expectedTrack]) return errAENoSuchObject;
        [app setValue:@(fmin(duration, fmax(0, target))) forKey:@"playerPosition"];
    } else if (action == OMPlayerActionShuffleOn || action == OMPlayerActionShuffleOff) {
        if (!music && ![[app valueForKey:@"shufflingEnabled"] boolValue]) return errAEEventNotHandled;
        [app setValue:@(action == OMPlayerActionShuffleOn) forKey:music ? @"shuffleEnabled" : @"shuffling"];
    } else if (music) {
        OSType mode = action == OMPlayerActionRepeatAll ? 'kAll' : (action == OMPlayerActionRepeatOne ? 'kRp1' : 'kRpO');
        [app setValue:@(mode) forKey:@"songRepeat"];
    } else {
        if (action == OMPlayerActionRepeatOne || ![[app valueForKey:@"repeatingEnabled"] boolValue]) return errAEEventNotHandled;
        [app setValue:@(action == OMPlayerActionRepeatAll) forKey:@"repeating"];
    }
    return noErr;
}

@implementation OMPlayerBridge
- (id)eventDidFail:(const AppleEvent *)event withError:(NSError *)error {
    self.failure = error;
    return nil;
}

+ (NSDictionary *)perform:(OMPlayerAction)action pid:(pid_t)pid previousTrack:(NSString *)previousTrack
                 position:(double)position askAccess:(BOOL)askAccess error:(NSError **)error {
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:pid];
    OSStatus access = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askAccess);
    if (access != noErr) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:access userInfo:nil];
        return nil;
    }
    OMPlayerBridge *delegate = [OMPlayerBridge new];
    SBApplication<OMPlayer> *app = (id)[SBApplication applicationWithProcessIdentifier:pid];
    if (!app || !app.running) {
        if (error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:procNotFound userInfo:nil];
        return nil;
    }
    app.timeout = 90; // Apple event ticks: 1.5 seconds.
    app.delegate = delegate;
    @try {
        switch (action) {
            case OMPlayerActionNext: [app nextTrack]; break;
            case OMPlayerActionPrevious: [app previousTrack]; break;
            case OMPlayerActionPlayPause: [app playpause]; break;
            case OMPlayerActionRead: break;
            default: {
                OSStatus status = playbackOption(app, delegate, action, previousTrack, position);
                if (status != noErr) {
                    if (error) *error = delegate.failure ?: [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
                    return nil;
                }
            }
        }
        if (delegate.failure) { if (error) *error = delegate.failure; return nil; }
        if (action != OMPlayerActionRead) return @{};
        OSType state = app.playerState;
        if (delegate.failure) { if (error) *error = delegate.failure; return nil; }
        if (state != 'kPSP' && state != 'kPSp') return @{};
        SBObject<OMTrack> *track = [app.currentTrack get];
        if (delegate.failure) { if (error) *error = delegate.failure; return nil; }
        if (![track respondsToSelector:@selector(name)]) return @{};
        NSString *title = track.name;
        if (delegate.failure) { if (error) *error = delegate.failure; return nil; }
        if (!title.length) return @{};
        NSString *artist = track.artist ?: @"";
        NSString *album = track.album ?: @"";
        NSString *identity = [track respondsToSelector:@selector(persistentID)] ? track.persistentID : [track id];
        if (delegate.failure) { if (error) *error = delegate.failure; return nil; }
        BOOL hasID = identity.length > 0;
        if (!hasID) identity = [NSString stringWithFormat:@"%@\n%@\n%@", title, artist, album];
        NSMutableDictionary *item = [@{@"title": title, @"artist": artist, @"album": album, @"id": identity,
                                      @"playing": @(state == 'kPSP')} mutableCopy];
        if ([track respondsToSelector:@selector(artworkUrl)]) {
            NSString *url = track.artworkUrl;
            if ([url isKindOfClass:NSString.class] && url.length <= 512) item[@"artworkURL"] = url;
        }
        if (![identity isEqualToString:previousTrack] && [track respondsToSelector:@selector(artworks)]) {
            SBElementArray *covers = track.artworks;
            if (covers.count) {
                NSData *cover = [(id<OMTrack>)covers[0] rawData];
                if ([cover isKindOfClass:NSData.class] && cover.length <= 8 * 1024 * 1024) item[@"artwork"] = cover;
            }
        }
        // A live stream may have metadata but no usable timeline.
        if (hasID && [track respondsToSelector:NSSelectorFromString(@"duration")] &&
            [app respondsToSelector:NSSelectorFromString(@"playerPosition")]) {
            @try {
                NSNumber *length = [track valueForKey:@"duration"];
                NSNumber *elapsed = [app valueForKey:@"playerPosition"];
                if (!delegate.failure && [length isKindOfClass:NSNumber.class] && [elapsed isKindOfClass:NSNumber.class]) {
                    item[@"duration"] = @(length.doubleValue / ([track respondsToSelector:@selector(persistentID)] ? 1 : 1000));
                    item[@"elapsed"] = elapsed;
                }
            } @catch (NSException *exception) {
                // Optional player properties can disappear during a track change.
            }
        }
        return item;
    } @catch (NSException *exception) {
        if (error) *error = delegate.failure ?: [NSError errorWithDomain:NSOSStatusErrorDomain code:errAEEventFailed userInfo:nil];
        return nil;
    } @finally {
        app.delegate = nil;
    }
}
@end
