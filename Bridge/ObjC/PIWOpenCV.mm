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

@end
