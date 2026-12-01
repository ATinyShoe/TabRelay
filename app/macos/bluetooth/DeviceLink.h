#import <IOBluetooth/IOBluetooth.h>
@interface DeviceLink : NSObject
@property(nonatomic, copy) void (^changed)(void);
@property(nonatomic, copy) BOOL (^acceptNewPair)(IOBluetoothDevice *device);
@property(nonatomic, readonly) BOOL ready;
@property(nonatomic, readonly) BOOL channelsOpen;
@property(nonatomic, readonly) BOOL published;
@property(nonatomic, readonly) BOOL connecting;
@property(nonatomic) BOOL legacyMouseReports;
@property(nonatomic, readonly) BOOL wideMouseReports;
@property(nonatomic, readonly, copy) NSString *status;
@property(nonatomic, readonly, strong) IOBluetoothDevice *target;
- (BOOL)publish;
- (void)selectTarget:(IOBluetoothDevice *)device;
- (void)connect;
- (void)disconnect;
- (void)cancelConnection;
- (void)endSession;
@property(nonatomic, copy) void (^motionWritable)(void);
- (BOOL)tryPointerMotion:(NSData *)report;
- (BOOL)sendPointer:(NSData *)report;
- (BOOL)sendReport:(NSData *)report;
- (void)stop;
@end
