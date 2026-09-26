#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs a block that may raise an Objective-C ``NSException`` (for example
/// ``-[AVCaptureSession commitConfiguration]`` failing graph validation) and
/// converts that exception into a Swift-catchable ``NSError`` instead of an
/// uncatchable C++ rethrow that aborts the process (SESCMT925).
///
/// - Returns: `YES` when the block completed without raising; `NO` when an
///   ``NSException`` was caught, in which case `error` (when non-NULL) is
///   populated with domain `ShotGuideObjCExceptionErrorDomain`.
BOOL SGRunCatchingObjCException(void (NS_NOESCAPE ^ _Nonnull block)(void),
                                NSError * _Nullable * _Nullable error);

extern NSErrorDomain const ShotGuideObjCExceptionErrorDomain;

NS_ASSUME_NONNULL_END
