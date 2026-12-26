#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <math.h>
#include <stdbool.h>

// CoreBrightness is private. Resolve its classes and check the selectors at runtime.
@protocol SDRBrightnessQuery <NSObject>
- (NSNumber *)currentSDRNitsWithError:(NSError **)error;
@end

@protocol DisplayQuery <NSObject>
- (id<SDRBrightnessQuery>)brightnessClient;
- (id)copyPropertyForKey:(NSString *)key error:(NSError **)error;
@end

@protocol CoreBrightnessQuery <NSObject>
- (BOOL)activateWithError:(NSError **)error;
- (id<DisplayQuery>)newDisplayClientForID:(uint64_t)displayID withError:(NSError **)error;
@end

typedef bool (*HDRModeReader)(CGDirectDisplayID);
typedef int (*BrightnessSliderReader)(CGDirectDisplayID, float *);

static const double referenceWhiteNits = 203.0;

static const char *displayMode(CGDirectDisplayID displayID, HDRModeReader readHDRMode) {
  if (CGDisplayIsBuiltin(displayID)) {
    return "内建屏";
  }
  if (!readHDRMode) {
    return "HDR 状态未知";
  }
  return readHDRMode(displayID) ? "HDR 开启" : "HDR 关闭";
}

static NSDictionary *dictionaryValue(id value) {
  return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static double numberValue(NSDictionary *dictionary, NSString *key) {
  id value = dictionary[key];
  return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : NAN;
}

static double sliderForNits(NSDictionary *status, double nits) {
  NSDictionary *curve = dictionaryValue(status[@"Slider"]);
  id type = curve[@"Type"];
  bool piecewise = [type isEqual:@"Generic non-LUT"];
  bool exponential = [type isKindOfClass:NSNumber.class] && [type unsignedIntegerValue] <= 3;
  if ((!piecewise && !exponential) || !isfinite(nits) || nits < 0) {
    return NAN;
  }

  double middle = numberValue(curve, piecewise ? @"L_Mid" : @"NitsMid");
  double maximum = numberValue(curve, piecewise ? @"L_Max" : @"NitsMax");
  double limit = numberValue(status, @"BrightnessLimit");
  if (!(maximum > middle && middle > 0) || (limit > 0 && nits > limit + 0.01)) {
    return NAN;
  }

  // Dynamic brightness scales the part of the range above the midpoint.
  NSDictionary *dynamic = dictionaryValue(status[@"DynamicSlider"]);
  if (numberValue(dynamic, @"Enabled") == 1 && nits > middle) {
    double scaledMaximum = maximum * numberValue(dynamic, @"Scaler");
    if (!(scaledMaximum > middle)) {
      return NAN;
    }
    nits = middle + (nits - middle) * (maximum - middle) / (scaledMaximum - middle);
  }
  if (nits > maximum + 0.01) {
    return NAN;
  }
  if (nits == 0) {
    return 0;
  }
  nits = fmin(nits, maximum);

  if (piecewise) {
    bool upper = nits >= middle;
    double slope = numberValue(curve, upper ? @"M2" : @"M1");
    double intercept = numberValue(curve, upper ? @"B2" : @"B1");
    return slope > 0 ? (log2(nits) - intercept) / slope : NAN;
  }

  double minimum = numberValue(curve, @"NitsMin");
  if (nits == minimum) {
    return 0;
  }
  // The non-LUT curve is normalized to its value at slider position 1.
  double scale = numberValue(curve, @"Coeff-B");
  double exponent = numberValue(curve, @"Coeff-C");
  if (!(nits > minimum && scale > 0 && exponent > 0)) {
    return NAN;
  }
  return pow(1 + log(nits / maximum) / scale, 1 / exponent);
}

static double estimateReferenceSlider(id<DisplayQuery> display) {
  if (![display respondsToSelector:@selector(copyPropertyForKey:error:)]) {
    return NAN;
  }
  NSDictionary *report = dictionaryValue([display copyPropertyForKey:@"StatusInfo" error:NULL]);
  NSDictionary *status = dictionaryValue(report[@"Display"]);
  if (numberValue(status, @"DisplayServicesCanChangeBrightness") == 0) {
    return NAN;
  }
  // Verify the curve against the live reading in the same status snapshot.
  double currentNits = numberValue(status, @"NitsPhysical");
  double currentSlider = numberValue(status, @"DisplayServicesBrightness");
  if (!(fabs(sliderForNits(status, currentNits) - currentSlider) < 0.005)) {
    return NAN;
  }
  return sliderForNits(status, referenceWhiteNits);
}

int main(void) {
  @autoreleasepool {
    NSArray<NSScreen *> *screens = NSScreen.screens;
    if (screens.count == 0) {
      fputs("未找到可查询的显示器。请在 macOS 图形登录会话的终端运行。\n", stderr);
      return 1;
    }

    void *coreBrightness = dlopen(
      "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
      RTLD_LAZY | RTLD_LOCAL);
    Class clientClass = coreBrightness ? NSClassFromString(@"CBClient") : Nil;
    id<CoreBrightnessQuery> client = [[clientClass alloc] init];
    if (![client respondsToSelector:@selector(activateWithError:)] ||
        ![client respondsToSelector:@selector(newDisplayClientForID:withError:)]) {
      fputs("此 macOS 版本的 CoreBrightness 白值查询接口不可用。\n", stderr);
      return 1;
    }

    NSError *activationError = nil;
    if (![client activateWithError:&activationError]) {
      fprintf(stderr, "无法连接 CoreBrightness（%s）。\n",
              activationError.localizedDescription.UTF8String ?: "原因未知");
      return 1;
    }

    void *coreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay",
                               RTLD_LAZY | RTLD_LOCAL);
    HDRModeReader readHDRMode = coreDisplay
      ? (HDRModeReader)dlsym(coreDisplay, "CoreDisplay_Display_IsHDRModeEnabled")
      : NULL;
    void *displayServices = dlopen(
      "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
      RTLD_LAZY | RTLD_LOCAL);
    BrightnessSliderReader readSlider = displayServices
      ? (BrightnessSliderReader)dlsym(displayServices, "DisplayServicesGetBrightness")
      : NULL;

    bool foundWhiteLevel = false;
    for (NSScreen *screen in screens) {
      puts("\n============== SDR 白值检测 ==============");
      printf("显示器名称: %s\n", screen.localizedName.UTF8String);
      NSNumber *screenNumber = screen.deviceDescription[@"NSScreenNumber"];
      CGDirectDisplayID displayID = screenNumber.unsignedIntValue;
      if (displayID == kCGNullDirectDisplay) {
        puts("当前 SDR 参考亮度: 不可用（缺少显示器 ID）");
        puts("==========================================");
        continue;
      }
      printf("显示器 ID: %u\n", displayID);
      printf("显示模式: %s\n", displayMode(displayID, readHDRMode));

      NSError *error = nil;
      id<DisplayQuery> display = [client newDisplayClientForID:displayID withError:&error];
      id<SDRBrightnessQuery> brightness = [display respondsToSelector:@selector(brightnessClient)]
        ? display.brightnessClient : nil;
      NSNumber *whiteLevel = [brightness respondsToSelector:@selector(currentSDRNitsWithError:)]
        ? [brightness currentSDRNitsWithError:&error] : nil;
      double nits = whiteLevel.doubleValue;
      if (whiteLevel == nil || !isfinite(nits) || nits < 0) {
        printf("当前 SDR 参考亮度: 不可用（%s）\n",
               error.localizedDescription.UTF8String ?: "显示器未提供读数");
        puts("==========================================");
        continue;
      }

      printf("当前 SDR 参考亮度: %.3f nits\n", nits);
      foundWhiteLevel = true;

      float slider = NAN;
      if (readSlider && readSlider(displayID, &slider) == 0 && slider >= 0 && slider <= 1) {
        printf("macOS 设置滑块: %.1f%%\n", slider * 100.0);
      } else {
        puts("macOS 设置滑块: 不可用");
      }

      double target = estimateReferenceSlider(display);
      printf("%.0f nits 参考目标的滑块估值: ", referenceWhiteNits);
      if (target >= 0 && target <= 1) {
        printf("%.2f%%\n", target * 100.0);
      } else {
        puts("不可用（当前亮度范围或曲线无法确认）");
      }
      puts("==========================================");
    }
    if (foundWhiteLevel) {
      puts("\n滑块估值按各显示器当前的系统亮度曲线计算。");
    }
    return foundWhiteLevel ? 0 : 1;
  }
}
