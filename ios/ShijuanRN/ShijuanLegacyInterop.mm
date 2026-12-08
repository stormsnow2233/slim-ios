#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <React/RCTReloadCommand.h>

extern "C" void ShijuanRegisterLegacyViewsAndReload(BOOL triggerReload) {
    Class interopClass = NSClassFromString(@"RCTLegacyViewManagerInteropComponentView");
    SEL sel = NSSelectorFromString(@"supportLegacyViewManagersWithPrefix:");
    if (interopClass && [interopClass respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSString *))objc_msgSend)(interopClass, sel, @"Shijuan");
    }
    if (triggerReload) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RCTTriggerReloadCommandListeners(@"Shijuan OTA Hot Update");
        });
    }
}
