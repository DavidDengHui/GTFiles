#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sangfor aTrust SDK 的薄封装：初始化、账号密码认证、二次认证、隧道启停。
/// 所有 SDK 调用均带异常护栏：任何 ObjC 异常都会转为 lastError 文案返回，
/// 不会让宿主 App 崩溃。仅真机有效（模拟器一律返回失败）。
@interface GTTunnelBridge : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, nullable) void (^onAuthSuccess)(NSString * _Nullable displayName);
@property (nonatomic, copy, nullable) void (^onAuthProcess)(NSInteger nextAuthType, NSString * _Nullable tip);
@property (nonatomic, copy, nullable) void (^onAuthFailed)(NSInteger code, NSString * _Nullable message);
@property (nonatomic, copy, nullable) void (^onTunnelStatus)(NSInteger status);

/// 最近一次异常的描述（无异常时为空串）。
@property (nonatomic, copy, readonly) NSString *lastError;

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
