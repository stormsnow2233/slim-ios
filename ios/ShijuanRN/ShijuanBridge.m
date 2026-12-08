#import <React/RCTBridgeModule.h>
#import <React/RCTEventEmitter.h>
#import <React/RCTViewManager.h>

@interface RCT_EXTERN_MODULE(ShijuanBridge, RCTEventEmitter)

RCT_EXTERN_METHOD(call:(NSString *)action
                  payload:(NSDictionary *)payload
                  resolver:(RCTPromiseResolveBlock)resolve
                  rejecter:(RCTPromiseRejectBlock)reject)

@end

@interface RCT_EXTERN_MODULE(ShijuanCurlPagerManager, RCTViewManager)

RCT_EXPORT_VIEW_PROPERTY(pages, NSArray)
RCT_EXPORT_VIEW_PROPERTY(currentPage, NSInteger)
RCT_EXPORT_VIEW_PROPERTY(paperColorHex, NSString)
RCT_EXPORT_VIEW_PROPERTY(textColorHex, NSString)
RCT_EXPORT_VIEW_PROPERTY(fontSize, CGFloat)
RCT_EXPORT_VIEW_PROPERTY(lineSpacing, CGFloat)
RCT_EXPORT_VIEW_PROPERTY(isComic, BOOL)
RCT_EXPORT_VIEW_PROPERTY(isJM, BOOL)
RCT_EXPORT_VIEW_PROPERTY(referer, NSString)
RCT_EXPORT_VIEW_PROPERTY(hasNextBoundary, BOOL)
RCT_EXPORT_VIEW_PROPERTY(nextBoundaryTitle, NSString)
RCT_EXPORT_VIEW_PROPERTY(onPageChanged, RCTDirectEventBlock)
RCT_EXPORT_VIEW_PROPERTY(onBoundaryReached, RCTDirectEventBlock)
RCT_EXPORT_VIEW_PROPERTY(onCenterTap, RCTDirectEventBlock)
RCT_EXPORT_VIEW_PROPERTY(onPreviewImage, RCTDirectEventBlock)

@end

@interface RCT_EXTERN_MODULE(ShijuanZoomImageManager, RCTViewManager)

RCT_EXPORT_VIEW_PROPERTY(uri, NSString)
RCT_EXPORT_VIEW_PROPERTY(referer, NSString)
RCT_EXPORT_VIEW_PROPERTY(isJM, BOOL)
RCT_EXPORT_VIEW_PROPERTY(zoomEnabled, BOOL)
RCT_EXPORT_VIEW_PROPERTY(fillWidth, BOOL)

@end
