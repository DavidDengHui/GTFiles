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
@property (nonatomic, copy, readwrite) NSString *lastError;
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

- (instancetype)init {
    self = [super init];
    if (self) { _lastError = @""; }
    return self;
}

- (void)recordException:(NSException *)e stage:(NSString *)stage {
    self.lastError = [NSString stringWithFormat:@"%@异常：%@ %@", stage, e.name ?: @"", e.reason ?: @""];
    NSLog(@"GTGoTunnel %@", self.lastError);
}

- (BOOL)setupWithServer:(NSString *)server {
#if TARGET_OS_SIMULATOR
    self.lastError = @"模拟器不支持 SDK（仅真机可用）";
    return NO;
#else
    if (_inited) { return YES; }
    @try {
        if (NSClassFromString(@"SFMobileSecuritySDK") == nil) {
            self.lastError = @"SDK 类未加载（framework 未嵌入？）";
            return NO;
        }
        _sdk = [SFMobileSecuritySDK sharedInstance];
        BOOL ok = [_sdk initSDK:SFSDKModeSupportVpn
                         flags:(SFSDKFlagsVpnModeTcp | SFSDKFlagsHostApplication)
                         extra:nil];
        if (!ok) {
            self.lastError = @"initSDK 返回失败";
            return NO;
        }
        if ([_sdk respondsToSelector:@selector(setSDKOption:value:)]) {
            [_sdk setSDKOption:SFSDKOptionLanguage value:@"zh_CN"];
        }
        [_sdk setAuthResultDelegate:self];
        @try {
            [[SFLog new] setLogConsoleEnable:YES];
        } @catch (NSException *e) {
            NSLog(@"GTGoTunnel SFLog 异常：%@", e.reason);
        }
        _tunnel = [SFTunnel new];
        [_tunnel setTunnelStatusDelegate:self];
        _inited = ok;
        self.lastError = @"";
        return ok;
    } @catch (NSException *e) {
        [self recordException:e stage:@"初始化"];
        return NO;
    }
#endif
}

- (BOOL)startAuthWithServer:(NSString *)server user:(NSString *)user password:(NSString *)password {
#if TARGET_OS_SIMULATOR
    self.lastError = @"模拟器不支持 SDK（仅真机可用）";
    return NO;
#else
    if (![self setupWithServer:server]) { return NO; }
    @try {
        NSURL *url = [NSURL URLWithString:server];
        if (!url) {
            self.lastError = @"服务器地址无效";
            return NO;
        }
        BOOL ok = [_sdk startPasswordAuth:url userName:user password:password];
        if (!ok) { self.lastError = self.lastError.length ? self.lastError : @"startPasswordAuth 返回失败"; }
        return ok;
    } @catch (NSException *e) {
        [self recordException:e stage:@"认证"];
        return NO;
    }
#endif
}

- (BOOL)submitSmsCode:(NSString *)code {
#if TARGET_OS_SIMULATOR
    self.lastError = @"模拟器不支持 SDK（仅真机可用）";
    return NO;
#else
    if (!_inited) { self.lastError = @"SDK 未初始化"; return NO; }
    @try {
        NSDictionary *data = @{ @"code": code ?: @"", @"sms_code": code ?: @"", @"valid_code": code ?: @"" };
        BOOL ok = [_sdk doSecondaryAuth:SFAuthTypeSMS data:data];
        if (!ok) { self.lastError = @"doSecondaryAuth 返回失败"; }
        return ok;
    } @catch (NSException *e) {
        [self recordException:e stage:@"短信验证"];
        return NO;
    }
#endif
}

- (void)startTunnel {
#if !TARGET_OS_SIMULATOR
    @try {
        if (_tunnel) { [_tunnel startTunnel]; }
    } @catch (NSException *e) {
        [self recordException:e stage:@"启动隧道"];
    }
#endif
}

- (void)stopTunnel {
#if !TARGET_OS_SIMULATOR
    @try {
        if (_tunnel) { [_tunnel stopTunnel]; }
    } @catch (NSException *e) {
        [self recordException:e stage:@"停止隧道"];
    }
#endif
}

- (NSInteger)tunnelStatus {
#if TARGET_OS_SIMULATOR
    return -1;
#else
    @try {
        return _tunnel ? (NSInteger)[_tunnel getTunnelStatus] : -1;
    } @catch (NSException *e) {
        [self recordException:e stage:@"读取状态"];
        return -1;
    }
#endif
}

- (void)logout {
#if !TARGET_OS_SIMULATOR
    @try {
        [_sdk logout];
    } @catch (NSException *e) {
        [self recordException:e stage:@"注销"];
    }
#endif
}

- (NSString *)sdkLogDir {
#if TARGET_OS_SIMULATOR
    return @"";
#else
    @try {
        return [[SFLog new] getSDKLogDir] ?: @"";
    } @catch (NSException *e) {
        return @"";
    }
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
