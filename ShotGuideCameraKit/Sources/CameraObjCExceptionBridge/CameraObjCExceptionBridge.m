#import "CameraObjCExceptionBridge.h"

NSErrorDomain const CameraObjCExceptionErrorDomain = @"CameraObjCExceptionErrorDomain";

BOOL CameraRunCatchingObjCException(void (NS_NOESCAPE ^block)(void),
                                    NSError * _Nullable * _Nullable error) {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            if (exception.name) { info[@"ExceptionName"] = exception.name; }
            if (exception.reason) { info[NSLocalizedDescriptionKey] = exception.reason; }
            if (exception.userInfo) { info[@"ExceptionUserInfo"] = exception.userInfo; }
            *error = [NSError errorWithDomain:CameraObjCExceptionErrorDomain
                                         code:0
                                     userInfo:info];
        }
        return NO;
    }
}
