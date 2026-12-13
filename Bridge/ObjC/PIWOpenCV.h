// Swift-facing OpenCV bridge. Pure Objective-C header: no C++ leaks into Swift.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One detected ArUco marker. Corners in pixels, TL, TR, BR, BL as printed.
@interface PIWMarker : NSObject
@property (nonatomic, readonly) NSInteger markerID;
/// 8 values: x0, y0, x1, y1, x2, y2, x3, y3.
@property (nonatomic, readonly) NSArray<NSNumber *> *corners;
- (instancetype)initWithID:(NSInteger)markerID corners:(NSArray<NSNumber *> *)corners NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

/// Lens calibration result. cameraMatrix = K row-major 3×3. distortion: standard = k1 k2 p1 p2 k3,
/// fisheye = k1..k4.
@interface PIWLensCalibration : NSObject
@property (nonatomic, readonly) BOOL ok;
@property (nonatomic, readonly) NSString *error;
@property (nonatomic, readonly) BOOL fisheye;
@property (nonatomic, readonly) NSInteger width;
@property (nonatomic, readonly) NSInteger height;
@property (nonatomic, readonly) NSArray<NSNumber *> *cameraMatrix;
@property (nonatomic, readonly) NSArray<NSNumber *> *distortion;
@property (nonatomic, readonly) double rmsPx;
@property (nonatomic, readonly) NSArray<NSNumber *> *perViewRmsPx;
/// Standard deviation of fx in pixels; negative when not computed (fisheye model).
@property (nonatomic, readonly) double focalStdPx;
/// Standard model: k3 was held at 0 (narrow view).
@property (nonatomic, readonly) BOOL k3Fixed;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface PIWOpenCV : NSObject

/// OpenCV version linked into the app, e.g. "4.11.0".
@property (class, nonatomic, readonly) NSString *opencvVersion;

/// Detects 4x4 ArUco markers (DICT_4X4_50) in an 8-bit luma buffer, sub-pixel corners.
+ (NSArray<PIWMarker *> *)detectMarkersInLuma:(const uint8_t *)luma
                                        width:(NSInteger)width
                                       height:(NSInteger)height
                                  bytesPerRow:(NSInteger)bytesPerRow;

/// Marker image (black on white, sidePx × sidePx bytes, 8-bit luma). nil for a bad id/size.
+ (nullable NSData *)markerImageWithID:(NSInteger)markerID sidePx:(NSInteger)sidePx;

/// Inner corners of a `cols`×`rows` checkerboard as x, y pairs (row-major, may start from
/// either end of the board), or nil if the whole board isn't visible. `quick` = live preview
/// mode (coarse, fast); use quick = NO for calibration views.
+ (nullable NSArray<NSNumber *> *)findChessboardInLuma:(const uint8_t *)luma
                                                 width:(NSInteger)width
                                                height:(NSInteger)height
                                           bytesPerRow:(NSInteger)bytesPerRow
                                                  cols:(NSInteger)cols
                                                  rows:(NSInteger)rows
                                                 quick:(BOOL)quick;

/// Calibrates the lens from views returned by findChessboard (quick = NO).
+ (PIWLensCalibration *)calibrateLensWithViews:(NSArray<NSArray<NSNumber *> *> *)views
                                          cols:(NSInteger)cols
                                          rows:(NSInteger)rows
                                   squareSizeM:(double)squareSizeM
                                         width:(NSInteger)width
                                        height:(NSInteger)height
                                       fisheye:(BOOL)fisheye;

@end

NS_ASSUME_NONNULL_END
