#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sangfor aTrust SDK 的薄封装：初始化、账号密码认证、二次认证、隧道启停。
/// 仅真机可用（模拟器下所有方法返回失败）。
@interface GTTunnelBridge : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, nullable) void (^onAuthSuccess)(NSString * _Nullable displayName);
@property (nonatomic, copy, nullable) void (^onAuthProcess)(NSInteger nextAuthType, NSString * _Nullable tip);
@property (nonatomic, copy, nullable) void (^onAuthFailed)(NSInteger code, NSString * _Nullable message);
@property (nonatomic, copy, nullable) void (^onTunnelStatus)(NSInteger status);

- (BOOL)setupWithServer:(NSString *)server;
- (BOOL)startAuthWithServer:(NSString *)server user:(NSString *)user password:(NSString *)password;
- (BOOL)submitSmsCode:(NSString *)code;
- (void)startTunnel;
- (void)stopTunnel;
- (NSInteger)tunnelStatus;
- (void)logout;
- (NSString *)sdkLogDir;

@end

NS_ASSUME_NONNULL_END
