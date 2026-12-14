#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sandbox escape that grants access to other app containers on iOS 26.0-27.2.
/// Uses the worse_query technique (App Group Caches swap -> containermanagerd
/// token -> sandbox_extension_consume). Needs the App Group entitlement.
@interface SandboxEscape : NSObject

+ (instancetype)shared;

/// Find the data container of the app with the given bundle ID.
/// Tries, in order: a path remembered from an earlier run, the LaunchServices
/// database (bundle id -> container mapping), listing the Data/Application
/// parent, and a fsgetpath object-id scan. Returns nil when the container
/// can't be found or reached.
- (nullable NSString *)findContainerForBundleID:(nonnull NSString *)bundleID;

/// Grant sandbox read-write access to the given path. Returns YES when the
/// path can afterwards be opened by FileManager.
- (BOOL)grantAccess:(nonnull NSString *)path;

/// Whether the escape can work on this device right now.
@property (nonatomic, readonly) BOOL available;

/// Human-readable status for the UI.
@property (nonatomic, readonly, copy) NSString *statusDescription;

/// The route that will be used: "worse_query" or "none".
@property (nonatomic, readonly, copy) NSString *route;

/// Diagnostics log (oldest lines dropped when long), for the in-app log view.
@property (nonatomic, readonly, copy) NSString *logText;

/// Progress line of the running container search, for the UI.
@property (atomic, readonly, copy, nullable) NSString *progressText;

@end

NS_ASSUME_NONNULL_END
