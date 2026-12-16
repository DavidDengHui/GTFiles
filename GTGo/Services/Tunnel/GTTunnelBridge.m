#import "GTTunnelBridge.h"

#if !TARGET_OS_SIMULATOR
#import <SangforSDK/SFMobileSecuritySDK.h>
#import <SangforSDK/SFTunnel.h>
#import <SangforSDK/SFLog.h>
#endif

@interface GTTunnelBridge ()
#if !TARGET_OS_SIMULATOR
<SFAuthResultDelegate, SFTunnelStatusDelegate>
#endif
@end

@implementation GTTunnelBridge {
#if !TARGET_OS_SIMULATOR
    SFMobileSecuritySDK *_sdk;
    SFTunnel *_tunnel;
    BOOL _inited;
#endif
}

+ (instancetype)shared {
    static GTTunnelBridge *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [GTTunnelBridge new]; });
    return shared;
}

- (BOOL)setupWithServer:(NSString *)server {
#if TARGET_OS_SIMULATOR
    return NO;
#else
    if (_inited) { return YES; }
    _sdk = [SFMobileSecuritySDK sharedInstance];
    BOOL ok = [_sdk initSDK:SFSDKModeSupportVpn
                     flags:(SFSDKFlagsVpnModeTcp | SFSDKFlagsHostApplication)
                     extra:nil];
    [_sdk setSDKOption:SFSDKOptionLanguage value:@"zh_CN"];
    [_sdk setAuthResultDelegate:self];
    [[SFLog new] setLogConsoleEnable:YES];
    _tunnel = [SFTunnel new];
    [_tunnel setTunnelStatusDelegate:self];
    _inited = ok;
    return ok;
#endif
}

- (BOOL)startAuthWithServer:(NSString *)server user:(NSString *)user password:(NSString *)password {
#if TARGET_OS_SIMULATOR
    return NO;
#else
    if (![self setupWithServer:server]) { return NO; }
    NSURL *url = [NSURL URLWithString:server];
    if (!url) { return NO; }
    return [_sdk startPasswordAuth:url userName:user password:password];
#endif
}

- (BOOL)submitSmsCode:(NSString *)code {
#if TARGET_OS_SIMULATOR
    return NO;
#else
    if (!_inited) { return NO; }
    NSDictionary *data = @{ @"code": code ?: @"", @"sms_code": code ?: @"", @"valid_code": code ?: @"" };
    return [_sdk doSecondaryAuth:SFAuthTypeSMS data:data];
#endif
}

- (void)startTunnel {
#if !TARGET_OS_SIMULATOR
    if (_tunnel) { [_tunnel startTunnel]; }
#endif
}

- (void)stopTunnel {
#if !TARGET_OS_SIMULATOR
    if (_tunnel) { [_tunnel stopTunnel]; }
#endif
}

- (NSInteger)tunnelStatus {
#if TARGET_OS_SIMULATOR
    return -1;
#else
    return _tunnel ? (NSInteger)[_tunnel getTunnelStatus] : -1;
#endif
}

- (void)logout {
#if !TARGET_OS_SIMULATOR
    [_sdk logout];
#endif
}

- (NSString *)sdkLogDir {
#if TARGET_OS_SIMULATOR
    return @"";
#else
    return [[SFLog new] getSDKLogDir] ?: @"";
#endif
}

#if !TARGET_OS_SIMULATOR
#pragma mark - SFAuthResultDelegate

- (void)onAuthSuccess:(SFBaseMessage *)message {
    if (self.onAuthSuccess) { self.onAuthSuccess(message.displayName); }
}

- (void)onAuthProcess:(SFAuthType)nextAuthType message:(SFBaseMessage *)message {
    if (self.onAuthProcess) { self.onAuthProcess((NSInteger)nextAuthType, message.errStr); }
}

- (void)onAuthFailed:(SFBaseMessage *)message {
    if (self.onAuthFailed) { self.onAuthFailed(message.errCode, message.errStr); }
}

#pragma mark - SFTunnelStatusDelegate

- (void)onTunnelStarted:(SFBaseMessage *)msg {
    if (self.onTunnelStatus) { self.onTunnelStatus((NSInteger)SFTunnelStatus_ONLINE); }
}

- (void)onTunnelStoped {
    if (self.onTunnelStatus) { self.onTunnelStatus((NSInteger)SFTunnelStatus_OFFLINE); }
}

- (void)onTunnelStatusChanged:(SFTunnelStatus)status {
    if (self.onTunnelStatus) { self.onTunnelStatus((NSInteger)status); }
}
#endif

@end
