#import <Foundation/Foundation.h>
#import <React/RCTLegacyViewManagerInteropComponentView.h>
#import <React/RCTReloadCommand.h>

extern "C" void ShijuanRegisterLegacyViewsAndReload(BOOL triggerReload) {
    [RCTLegacyViewManagerInteropComponentView supportLegacyViewManagersWithPrefix:@"Shijuan"];
    if (triggerReload) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RCTTriggerReloadCommandListeners(@"Shijuan OTA Hot Update");
        });
    }
}
