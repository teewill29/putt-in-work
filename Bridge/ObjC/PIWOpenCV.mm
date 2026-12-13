#import "PIWOpenCV.h"

#include "PIWVisionCore.hpp"

@implementation PIWMarker

- (instancetype)initWithID:(NSInteger)markerID corners:(NSArray<NSNumber *> *)corners {
    if ((self = [super init])) {
        _markerID = markerID;
        _corners = [corners copy];
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<PIWMarker %ld %@>", (long)_markerID, _corners];
}

@end

static NSArray<NSNumber *> *PIWNumbers(const double *v, size_t n) {
    NSMutableArray<NSNumber *> *out = [NSMutableArray arrayWithCapacity:n];
    for (size_t i = 0; i < n; ++i) [out addObject:@(v[i])];
    return out;
}

@interface PIWLensCalibration ()
- (instancetype)initWithResult:(const piw::LensCalibrationResult &)r NS_DESIGNATED_INITIALIZER;
@end

@implementation PIWLensCalibration

- (instancetype)initWithResult:(const piw::LensCalibrationResult &)r {
    if ((self = [super init])) {
        _ok = r.ok;
        _error = [NSString stringWithUTF8String:r.error.c_str()];
        _fisheye = r.model == piw::LensModel::fisheye;
        _width = r.width;
        _height = r.height;
        _cameraMatrix = PIWNumbers(r.K, 9);
        _distortion = PIWNumbers(r.D.data(), r.D.size());
        _rmsPx = r.rmsPx;
        _perViewRmsPx = PIWNumbers(r.perViewRmsPx.data(), r.perViewRmsPx.size());
        _focalStdPx = r.focalStdPx;
        _k3Fixed = r.k3Fixed;
    }
    return self;
}

@end

@implementation PIWOpenCV

+ (NSString *)opencvVersion {
    return [NSString stringWithUTF8String:piw::opencvVersion().c_str()];
}

+ (NSArray<PIWMarker *> *)detectMarkersInLuma:(const uint8_t *)luma
                                        width:(NSInteger)width
                                       height:(NSInteger)height
                                  bytesPerRow:(NSInteger)bytesPerRow {
    const auto found = piw::detectArucoMarkers(luma, (int)width, (int)height, (size_t)bytesPerRow);
    NSMutableArray<PIWMarker *> *out = [NSMutableArray arrayWithCapacity:found.size()];
    for (const auto &m : found) {
        NSMutableArray<NSNumber *> *c = [NSMutableArray arrayWithCapacity:8];
        for (double v : m.corners) [c addObject:@(v)];
        [out addObject:[[PIWMarker alloc] initWithID:m.id corners:c]];
    }
    return out;
}

+ (NSData *)markerImageWithID:(NSInteger)markerID sidePx:(NSInteger)sidePx {
    const auto img = piw::renderArucoMarker((int)markerID, (int)sidePx);
    if (img.empty()) return nil;
    return [NSData dataWithBytes:img.data() length:img.size()];
}

+ (NSArray<NSNumber *> *)findChessboardInLuma:(const uint8_t *)luma
                                        width:(NSInteger)width
                                       height:(NSInteger)height
                                  bytesPerRow:(NSInteger)bytesPerRow
                                         cols:(NSInteger)cols
                                         rows:(NSInteger)rows
                                        quick:(BOOL)quick {
    std::vector<float> xy;
    if (!piw::findChessboard(luma, (int)width, (int)height, (size_t)bytesPerRow, (int)cols, (int)rows, xy, quick))
        return nil;
    NSMutableArray<NSNumber *> *out = [NSMutableArray arrayWithCapacity:xy.size()];
    for (float v : xy) [out addObject:@(v)];
    return out;
}

+ (PIWLensCalibration *)calibrateLensWithViews:(NSArray<NSArray<NSNumber *> *> *)views
                                          cols:(NSInteger)cols
                                          rows:(NSInteger)rows
                                   squareSizeM:(double)squareSizeM
                                         width:(NSInteger)width
                                        height:(NSInteger)height
                                       fisheye:(BOOL)fisheye {
    std::vector<std::vector<float>> v;
    v.reserve(views.count);
    for (NSArray<NSNumber *> *view in views) {
        std::vector<float> xy;
        xy.reserve(view.count);
        for (NSNumber *n in view) xy.push_back(n.floatValue);
        v.push_back(std::move(xy));
    }
    const auto r = piw::calibrateLens(v, (int)cols, (int)rows, squareSizeM, (int)width, (int)height,
                                      fisheye ? piw::LensModel::fisheye : piw::LensModel::standard);
    return [[PIWLensCalibration alloc] initWithResult:r];
}

@end
