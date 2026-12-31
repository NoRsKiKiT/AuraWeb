#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Sets WKWebpagePreferences.isLockdownModeEnabled inside an Objective-C @try/@catch block.
/// iOS 27.3 WebKit can raise an uncaught NSException from -[WKWebpagePreferences setLockdownModeEnabled:].
/// Returns nil on success, or "<name>: <reason>" if an NSException was caught.
FOUNDATION_EXPORT NSString * _Nullable DarkOnionSafeSetLockdownMode(
    WKWebpagePreferences *preferences,
    BOOL enabled
);

NS_ASSUME_NONNULL_END
