#import "HeadphoneBridge.h"
#import <IOBluetooth/IOBluetooth.h>

// Component readings vary by model and macOS version. Missing values are not zero.
static NSNumber *reading(IOBluetoothDevice *device, NSString *key) {
    if (![device respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        id value = [device valueForKey:key];
        if (![value isKindOfClass:NSNumber.class]) return nil;
        NSInteger percent = [value integerValue];
        return percent >= 0 && percent <= 100 ? @(percent) : nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

NSArray<NSDictionary<NSString *, id> *> *OMConnectedHeadphones(void) {
    @autoreleasepool {
        NSArray *paired = IOBluetoothDevice.pairedDevices;
        if (!paired) return nil;
        NSMutableArray *results = [NSMutableArray array];
        for (IOBluetoothDevice *device in paired) {
            if (!device.isConnected || !device.addressString.length) continue;
            NSString *name = device.name ?: @"";
            NSNumber *left = reading(device, @"batteryPercentLeft");
            NSNumber *right = reading(device, @"batteryPercentRight");
            BOOL beats = [name localizedCaseInsensitiveContainsString:@"beats"];
            BOOL earbuds = device.deviceClassMajor == kBluetoothDeviceClassMajorAudio && (left != nil || right != nil);
            if (!beats && ![name localizedCaseInsensitiveContainsString:@"airpods"] && !earbuds) continue;
            NSMutableDictionary *levels = [NSMutableDictionary dictionary];
            if (left) levels[@"Left"] = left;
            if (right) levels[@"Right"] = right;
            NSNumber *batteryCase = reading(device, @"batteryPercentCase");
            if (batteryCase) levels[@"Case"] = batteryCase;
            if (!left && !right) {
                NSNumber *combined = reading(device, @"batteryPercentSingle") ?: reading(device, @"batteryPercentCombined")
                    ?: reading(device, @"batteryPercent");
                if (combined) levels[@"Battery"] = combined;
            }
            [results addObject:@{@"id": device.addressString, @"name": name.length ? name : @"Headphones",
                                 @"symbol": beats ? @"headphones" : @"airpodspro", @"levels": levels}];
        }
        return results;
    }
}
