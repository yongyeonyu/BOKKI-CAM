#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void * _Nullable SGPanoramaHandle;

NSUInteger sgPanoramaMaximumFrameCount(void);
SGPanoramaHandle _Nullable sgPanoramaCreate(void);
void sgPanoramaDestroy(SGPanoramaHandle _Nullable handle);
void sgPanoramaReset(SGPanoramaHandle _Nullable handle);
void sgPanoramaRequestCancel(SGPanoramaHandle _Nullable handle);
BOOL sgPanoramaIsCancellationRequested(SGPanoramaHandle _Nullable handle);
void sgPanoramaSetReverse(
    SGPanoramaHandle _Nullable handle,
    BOOL reverse
);
BOOL sgPanoramaAppend(
    SGPanoramaHandle _Nullable handle,
    CVPixelBufferRef _Nonnull pixelBuffer,
    BOOL preview
);
NSData * _Nullable sgPanoramaPreviewJPEG(SGPanoramaHandle _Nullable handle);
NSData * _Nullable sgPanoramaFinishJPEG(SGPanoramaHandle _Nullable handle);

#ifdef __cplusplus
}
#endif
