#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, CarPlaySiriStatus) {
    CarPlaySiriStatusApplied = 0,
    CarPlaySiriStatusNotConnected = 1,
    CarPlaySiriStatusUnsupported = 2,
    CarPlaySiriStatusFailed = 3,
};

NSString *carplaysiri_status_message(CarPlaySiriStatus status);
void carplaysiri_apply(void (^done)(CarPlaySiriStatus status, NSString *message));
