#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// STABOPT1214: Runs an Objective-C block and converts any raised `NSException`
/// into a Swift-catchable `NSError` (domain `CameraObjCExceptionErrorDomain`).
BOOL CameraRunCatchingObjCException(void (NS_NOESCAPE ^ _Nonnull block)(void),
                                    NSError * _Nullable * _Nullable error);

extern NSErrorDomain const CameraObjCExceptionErrorDomain;

NS_ASSUME_NONNULL_END
