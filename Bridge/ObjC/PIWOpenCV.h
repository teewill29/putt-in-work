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

@end

NS_ASSUME_NONNULL_END
