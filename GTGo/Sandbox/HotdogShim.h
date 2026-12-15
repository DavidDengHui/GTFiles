// Minimal shims for the hotd0g port so GTGo's Sandbox layer can host it.
// Sources: WQ Files (kolbicz/WQFiles, GPL-3.0-or-later) WQAccessSafety.h.
#import <Foundation/Foundation.h>

/// Log a diagnostic line; routed to stderr/Console (visible in Xcode and the
/// crash log tooling). Same call shape as WQ Files' wq_log.
static inline void wq_log(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static inline void wq_log(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[hotdog] %@", line);
}

/// The bundle ID the Siri Shortcuts service identifies a client by: the part
/// after the team ID of the application-identifier entitlement, or the code
/// signing identifier. (Verbatim from WQ Files' WQAccessSafety.h.)
static inline NSString *WQSiriClientBundleID(NSString *applicationIdentifier, NSString *signingIdentifier)
{
    if (applicationIdentifier.length) {
        NSRange dot = [applicationIdentifier rangeOfString:@"."];
        if (dot.location == NSNotFound) return applicationIdentifier;
        NSString *bundle = [applicationIdentifier substringFromIndex:NSMaxRange(dot)];
        return bundle.length ? bundle : nil;
    }
    return signingIdentifier.length ? signingIdentifier : nil;
}

/// Identity localization shims（GTGo 仅中文）：原样返回输入。
static inline NSString *WQLocalized(NSString *key) { return key; }

static inline NSString *WQLocalizedFormat(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static inline NSString *WQLocalizedFormat(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return line;
}

/// Verbatim from WQ Files' WQAccessSafety.h（Signulous 签名特征判断，仅用于文案）。
static inline BOOL WQSiriIDLooksLikeSignulous(NSString *bundleID)
{
    if (!bundleID.length) return NO;
    NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:@"^app\\.[a-z]+[0-9]+\\.[a-z]+[0-9]+$" options:0 error:nil];
    return [pattern firstMatchInString:bundleID options:0 range:NSMakeRange(0, bundleID.length)] != nil;
}
