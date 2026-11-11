#import "PanoramaOpenCVBridge.h"

#include <OpenCV/opencv.hpp>
#include <OpenCV/stitching.hpp>
#include <OpenCV/stitching/detail/matchers.hpp>
#include <OpenCV/stitching/warpers.hpp>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <memory>
#include <vector>

namespace {

constexpr int kPreviewMaxDimension = 640;
constexpr int kFullMaxDimension = 1920;
constexpr size_t kMaximumFrameCount = 18;
constexpr size_t kPreviewFrameInterval = 6;
constexpr auto kMinimumPreviewInterval = std::chrono::milliseconds(700);

struct PanoramaState {
    std::vector<cv::Mat> fullFrames;
    std::vector<cv::Mat> previewFrames;
    NSData *lastPreviewJPEG = nil;
    bool reverse = false;
    std::atomic_bool cancellationRequested {false};
    std::chrono::steady_clock::time_point lastPreviewTime;
    bool hasPreviewTime = false;
};

cv::Mat imageFromPixelBuffer(CVPixelBufferRef pixelBuffer, int maximumDimension) {
    const OSType pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer);
    const bool isBGRA = pixelFormat == kCVPixelFormatType_32BGRA;
    const bool isNV12 = pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    if (!isBGRA && !isNV12) return {};
    if (CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) {
        return {};
    }
    auto unlock = [&] {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    };

    cv::Mat result;
    if (isNV12) {
        auto *yBase = static_cast<unsigned char *>(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0));
        auto *uvBase = static_cast<unsigned char *>(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1));
        const size_t width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0);
        const size_t height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0);
        const size_t yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0);
        const size_t uvBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1);
        if (yBase == nullptr || uvBase == nullptr || width == 0 || height == 0) {
            unlock();
            return {};
        }
        cv::Mat y(static_cast<int>(height), static_cast<int>(width), CV_8UC1, yBase, yBytesPerRow);
        cv::Mat uv(static_cast<int>(height / 2), static_cast<int>(width / 2), CV_8UC2, uvBase, uvBytesPerRow);
        cv::Mat bgr;
        cv::cvtColorTwoPlane(y, uv, bgr, cv::COLOR_YUV2BGR_NV12);
        result = bgr.clone();
    } else {
        auto *baseAddress = static_cast<unsigned char *>(CVPixelBufferGetBaseAddress(pixelBuffer));
        const size_t width = CVPixelBufferGetWidth(pixelBuffer);
        const size_t height = CVPixelBufferGetHeight(pixelBuffer);
        const size_t bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer);
        if (baseAddress == nullptr || width == 0 || height == 0) {
            unlock();
            return {};
        }
        cv::Mat bgra(static_cast<int>(height), static_cast<int>(width), CV_8UC4, baseAddress, bytesPerRow);
        cv::Mat bgr;
        cv::cvtColor(bgra, bgr, cv::COLOR_BGRA2BGR);
        result = bgr.clone();
    }
    unlock();

    const int currentMaximum = std::max(result.cols, result.rows);
    if (currentMaximum > maximumDimension) {
        const double scale = static_cast<double>(maximumDimension) / currentMaximum;
        cv::resize(result, result, cv::Size(), scale, scale, cv::INTER_AREA);
    }
    return result;
}

NSData *jpegData(const cv::Mat &image, int quality) {
    if (image.empty()) return nil;
    std::vector<unsigned char> encoded;
    const std::vector<int> parameters = {cv::IMWRITE_JPEG_QUALITY, quality};
    if (!cv::imencode(".jpg", image, encoded, parameters)) return nil;
    return [NSData dataWithBytes:encoded.data() length:encoded.size()];
}

NSData *stitchFrames(
    const std::vector<cv::Mat> &frames,
    bool preview,
    bool reverse,
    const std::atomic_bool &cancellationRequested
) {
    if (frames.size() < 2 || cancellationRequested.load(std::memory_order_relaxed)) return nil;
    // REVIEW1111: the stitcher throws on a degenerate sweep or a failed allocation; nil selects the strip fallback.
    try {
    std::vector<cv::Mat> ordered = reverse
        ? std::vector<cv::Mat>(frames.rbegin(), frames.rend())
        : frames;
    cv::Ptr<cv::Stitcher> stitcher = cv::Stitcher::create(cv::Stitcher::PANORAMA);
    stitcher->setFeaturesFinder(cv::ORB::create(1'500));
    stitcher->setFeaturesMatcher(
        cv::makePtr<cv::detail::BestOf2NearestRangeMatcher>(2, false, 0.3f)
    );
    stitcher->setWarper(cv::makePtr<cv::CylindricalWarper>());
    stitcher->setRegistrationResol(preview ? 0.2 : 0.6);
    stitcher->setSeamEstimationResol(preview ? 0.05 : 0.1);
    stitcher->setCompositingResol(preview ? 0.6 : -1);
    stitcher->setPanoConfidenceThresh(0.3);
    stitcher->setWaveCorrection(true);
    stitcher->setWaveCorrectKind(cv::detail::WAVE_CORRECT_HORIZ);
    if (stitcher->estimateTransform(ordered) != cv::Stitcher::OK
        || cancellationRequested.load(std::memory_order_relaxed)) {
        return nil;
    }
    cv::Mat panorama;
    if (stitcher->composePanorama(panorama) != cv::Stitcher::OK
        || panorama.empty()
        || cancellationRequested.load(std::memory_order_relaxed)) {
        return nil;
    }
    cv::UMat resultMask = stitcher->resultMask();
    if (!resultMask.empty()) {
        const cv::Rect contentBounds = cv::boundingRect(resultMask);
        if (contentBounds.area() > 0 && contentBounds != cv::Rect(0, 0, panorama.cols, panorama.rows)) {
            panorama = panorama(contentBounds).clone();
        }
    }
    return jpegData(panorama, preview ? 82 : 94);
    } catch (...) {
        return nil;
    }
}

} // namespace

extern "C" NSUInteger sgPanoramaMaximumFrameCount(void) {
    return kMaximumFrameCount;
}

extern "C" SGPanoramaHandle sgPanoramaCreate(void) {
    return new PanoramaState();
}

extern "C" void sgPanoramaDestroy(SGPanoramaHandle handle) {
    delete static_cast<PanoramaState *>(handle);
}

extern "C" void sgPanoramaReset(SGPanoramaHandle handle) {
    auto *state = static_cast<PanoramaState *>(handle);
    if (state == nullptr) return;
    state->fullFrames.clear();
    state->previewFrames.clear();
    state->lastPreviewJPEG = nil;
    state->cancellationRequested.store(false, std::memory_order_relaxed);
    state->hasPreviewTime = false;
}

extern "C" void sgPanoramaRequestCancel(SGPanoramaHandle handle) {
    auto *state = static_cast<PanoramaState *>(handle);
    if (state != nullptr) {
        state->cancellationRequested.store(true, std::memory_order_relaxed);
    }
}

extern "C" BOOL sgPanoramaIsCancellationRequested(SGPanoramaHandle handle) {
    auto *state = static_cast<PanoramaState *>(handle);
    return state != nullptr
        && state->cancellationRequested.load(std::memory_order_relaxed);
}

extern "C" void sgPanoramaSetReverse(SGPanoramaHandle handle, BOOL reverse) {
    auto *state = static_cast<PanoramaState *>(handle);
    if (state != nullptr) state->reverse = reverse;
}

extern "C" BOOL sgPanoramaAppend(
    SGPanoramaHandle handle,
    CVPixelBufferRef pixelBuffer,
    BOOL preview
) {
    auto *state = static_cast<PanoramaState *>(handle);
    if (state == nullptr
        || pixelBuffer == nullptr
        || state->cancellationRequested.load(std::memory_order_relaxed)
        || state->fullFrames.size() >= kMaximumFrameCount) return false;
    // REVIEW1111: an OpenCV exception (bad size, out of memory) ends this frame, not the app.
    cv::Mat full;
    cv::Mat low;
    try {
        full = imageFromPixelBuffer(pixelBuffer, kFullMaxDimension);
        if (full.empty()) return false;
        const int fullMaximum = std::max(full.cols, full.rows);
        if (fullMaximum > kPreviewMaxDimension) {
            const double scale = static_cast<double>(kPreviewMaxDimension) / fullMaximum;
            cv::resize(full, low, cv::Size(), scale, scale, cv::INTER_AREA);
        } else {
            low = full.clone();
        }
    } catch (...) {
        return false;
    }
    state->fullFrames.push_back(std::move(full));
    state->previewFrames.push_back(std::move(low));
    const auto now = std::chrono::steady_clock::now();
    const bool previewIntervalElapsed = !state->hasPreviewTime
        || now - state->lastPreviewTime >= kMinimumPreviewInterval;
    if (preview
        && state->previewFrames.size() >= 3
        && state->previewFrames.size() % kPreviewFrameInterval == 0
        && previewIntervalElapsed) {
        state->lastPreviewTime = now;
        state->hasPreviewTime = true;
        if (NSData *data = stitchFrames(
                state->previewFrames,
                true,
                state->reverse,
                state->cancellationRequested
            )) {
            state->lastPreviewJPEG = data;
        }
    }
    return true;
}

extern "C" NSData *sgPanoramaPreviewJPEG(SGPanoramaHandle handle) {
    auto *state = static_cast<PanoramaState *>(handle);
    return state == nullptr ? nil : state->lastPreviewJPEG;
}

extern "C" NSData *sgPanoramaFinishJPEG(SGPanoramaHandle handle) {
    auto *state = static_cast<PanoramaState *>(handle);
    if (state == nullptr) return nil;
    return stitchFrames(
        state->fullFrames,
        false,
        state->reverse,
        state->cancellationRequested
    );
}
