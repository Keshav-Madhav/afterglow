// nowplaying: prints what this Mac is playing, one JSON object per line.
//
// Since macOS 15.4 only Apple-signed programs may ask the system "what is playing?".
// /usr/bin/perl is Apple-signed, so the app starts perl, perl loads this small library, and
// this library asks. It reads title, artist, album, artwork and play state, and passes on the
// app's playback buttons (play, next, back, skip, seek). It opens no network connection and writes no files.

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

typedef void (*RegisterFn)(dispatch_queue_t);
typedef void (*InfoFn)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*PlayingFn)(dispatch_queue_t, void (^)(Boolean));
typedef void (*ClientFn)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*BundleFn)(id);
typedef Boolean (*SendFn)(int, NSDictionary *);
typedef void (*SeekFn)(double);

static InfoFn getInfo;
static PlayingFn getPlaying;
static ClientFn getClient;
static BundleFn bundleID, parentBundleID;
static SendFn sendCommand;
static SeekFn seekTo;
static NSString *lastLine, *lastArtKey;
static dispatch_queue_t queue;

static void emit(NSDictionary *info, BOOL playing, NSString *app) {
    NSString *(^text)(NSString *) = ^NSString *(NSString *key) {
        id v = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
        return [v isKindOfClass:NSString.class] ? v : @"";
    };
    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (![art isKindOfClass:NSData.class]) art = nil;
    uint64_t hash = 1469598103934665603ULL;              // FNV-1a; NSData's own hash reads only the first bytes
    for (NSUInteger i = 0; i < art.length; i++) hash = (hash ^ ((const uint8_t *)art.bytes)[i]) * 1099511628211ULL;
    NSString *artKey = art ? [NSString stringWithFormat:@"%lu-%llx", (unsigned long)art.length, hash] : @"";

    NSMutableDictionary *out = [@{
        @"title": text(@"Title"), @"artist": text(@"Artist"), @"album": text(@"Album"),
        @"playing": @(playing), @"app": app ?: @"", @"artKey": artKey,
        // Where the song was, and when that was, so the app can tell where it is now.
        @"at": @([info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue]),
        @"when": @([info[@"kMRMediaRemoteNowPlayingInfoTimestamp"] isKindOfClass:NSDate.class] ? [info[@"kMRMediaRemoteNowPlayingInfoTimestamp"] timeIntervalSince1970] : 0),
        @"rate": @([info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue]),
        @"length": @((NSInteger)[info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue]),
        // Whether "seek" can be passed on at all (whether the player honours it, nothing here says).
        // (BOOL, not the C comparison: that boxes as the number 1, which JSON writes as 1, not true, and the app's
        // decoder dropped every line for it; Afterglow 1.2.0 saw nothing playing)
        @"canSeek": @((BOOL)(seekTo != NULL)),
    } mutableCopy];
    NSData *head = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil];
    NSString *line = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
    if ([line isEqualToString:lastLine]) return;      // nothing changed
    lastLine = line;

    // Artwork is large, so it is sent only when it differs from the last one sent.
    if (art && ![artKey isEqualToString:lastArtKey]) {
        out[@"art"] = [art base64EncodedStringWithOptions:0];
        lastArtKey = artKey;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void refresh(void) {
    getInfo(queue, ^(CFDictionaryRef raw) {
        NSDictionary *info = raw ? [(__bridge NSDictionary *)raw copy] : @{};
        getPlaying(queue, ^(Boolean playing) {
            if (!getClient) { emit(info, playing, nil); return; }
            getClient(queue, ^(id client) {
                NSString *app = nil;
                if (client && parentBundleID) app = (__bridge NSString *)parentBundleID(client);
                if (!app.length && client && bundleID) app = (__bridge NSString *)bundleID(client);
                emit(info, playing, app);
            });
        });
    });
}

// One command per line on stdin: "play" (toggles), "next", "back", "skip <seconds>" (from where it is now), or
// "seek <seconds>" (to that point of the song).
static void obey(NSString *line) {
    NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
    if ([w[0] isEqual:@"play"] && sendCommand) sendCommand(2, nil);
    else if ([w[0] isEqual:@"next"] && sendCommand) sendCommand(4, nil);
    else if ([w[0] isEqual:@"back"] && sendCommand) sendCommand(5, nil);
    else if ([w[0] isEqual:@"skip"] && w.count == 2 && seekTo) {
        double by = w[1].doubleValue;
        getInfo(queue, ^(CFDictionaryRef raw) {
            NSDictionary *info = (__bridge NSDictionary *)raw;
            double at = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
            NSDate *when = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
            if ([when isKindOfClass:NSDate.class])
                at += -when.timeIntervalSinceNow * [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
            double end = [info[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
            at = MAX(0, at + by);
            seekTo(end > 1 ? MIN(at, end - 1) : at);
        });
    } else if ([w[0] isEqual:@"seek"] && w.count == 2 && seekTo) {
        double to = MAX(0, w[1].doubleValue);
        if (!isfinite(to)) return;
        getInfo(queue, ^(CFDictionaryRef raw) {
            double end = [((__bridge NSDictionary *)raw)[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
            seekTo(end > 1 ? MIN(to, end - 1) : to);
        });
    }
}

__attribute__((visibility("default"))) void nowplaying_run(void) {
    @autoreleasepool {
        void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        RegisterFn reg = mr ? (RegisterFn)dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications") : NULL;
        getInfo = mr ? (InfoFn)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo") : NULL;
        getPlaying = mr ? (PlayingFn)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") : NULL;
        if (!reg || !getInfo || !getPlaying) { fputs("{\"error\":\"unavailable\"}\n", stdout); fflush(stdout); exit(2); }
        getClient = (ClientFn)dlsym(mr, "MRMediaRemoteGetNowPlayingClient");
        bundleID = (BundleFn)dlsym(mr, "MRNowPlayingClientGetBundleIdentifier");
        parentBundleID = (BundleFn)dlsym(mr, "MRNowPlayingClientGetParentAppBundleIdentifier");

        sendCommand = (SendFn)dlsym(mr, "MRMediaRemoteSendCommand");
        seekTo = (SeekFn)dlsym(mr, "MRMediaRemoteSetElapsedTime");

        queue = dispatch_queue_create("nowplaying", DISPATCH_QUEUE_SERIAL);
        reg(queue);
        for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
                dispatch_async(queue, ^{ refresh(); });
                // Players often send the artwork a moment after the title.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), queue, ^{ refresh(); });
            }];
        }
        dispatch_async(queue, ^{ refresh(); });

        // The app holds the other end of stdin. When the app goes away, so do we.
        dispatch_source_t gone = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
        NSMutableString *typed = [NSMutableString string];
        dispatch_source_set_event_handler(gone, ^{
            char b[256];
            ssize_t n = read(STDIN_FILENO, b, sizeof b);
            if (n <= 0) exit(0);
            [typed appendString:[[NSString alloc] initWithBytes:b length:n encoding:NSASCIIStringEncoding] ?: @""];
            NSRange end;
            while ((end = [typed rangeOfString:@"\n"]).location != NSNotFound) {
                obey([typed substringToIndex:end.location]);
                [typed deleteCharactersInRange:NSMakeRange(0, end.location + 1)];
            }
        });
        dispatch_resume(gone);
        CFRunLoopRun();
    }
}
