#import "WebKitLockdownHelper.h"

NSString * _Nullable DarkOnionSafeSetLockdownMode(
    WKWebpagePreferences *preferences,
    BOOL enabled
) {
    if (preferences == nil) {
        return nil;
    }
    if (![preferences respondsToSelector:@selector(setLockdownModeEnabled:)]) {
        return @"UnsupportedSelector: setLockdownModeEnabled: unavailable";
    }
    @try {
        if (@available(iOS 16.0, *)) {
            preferences.lockdownModeEnabled = enabled;
        }
        return nil;
    } @catch (NSException *exception) {
        NSString *name = exception.name ?: @"NSException";
        NSString *reason = exception.reason ?: @"unknown reason";
        return [NSString stringWithFormat:@"%@: %@", name, reason];
    }
}
