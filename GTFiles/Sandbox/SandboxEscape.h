#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sandbox escape that grants read access to other app containers on iOS 16+.
/// Uses worse_query on iOS 26-27.2 (needs App Group entitlement) and hotd0g
/// as fallback (needs Siri entitlement and FileProvider carrier).
@interface SandboxEscape : NSObject

+ (instancetype)shared;

/// Find a container UUID whose .com.apple.mobile_container_manager.metadata.plist
/// has MCMMetadataIdentifier matching bundleID. Scans all UUID directories under
/// /private/var/mobile/Containers/Data/Application. Returns nil when denied.
- (nullable NSString *)findContainerForBundleID:(nonnull NSString *)bundleID;

/// Grant sandbox read access to the given path. Returns YES when access is
/// granted; the path can then be opened by FileManager.
- (BOOL)grantAccess:(nonnull NSString *)path;

/// Whether the escape can work on this device right now.
@property (nonatomic, readonly) BOOL available;

/// Human-readable status for the UI.
@property (nonatomic, readonly, copy) NSString *statusDescription;

/// The route that will be used: "worse_query" or "hotd0g" or @"none".
@property (nonatomic, readonly, copy) NSString *route;

@end

NS_ASSUME_NONNULL_END