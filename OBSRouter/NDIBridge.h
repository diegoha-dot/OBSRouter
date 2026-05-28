#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

@interface NDIBridge : NSObject

- (BOOL)startWithName:(NSString *)name frameRate:(NSInteger)fps;
- (void)sendVideo:(CVPixelBufferRef)pixelBuffer;
- (void)sendVideoWithFrameRate:(CVPixelBufferRef)pixelBuffer frameRate:(NSInteger)fps;
- (void)sendAudio:(AVAudioPCMBuffer *)audioBuffer sampleRate:(NSInteger)sampleRate channels:(NSInteger)channels;
- (NSInteger)connectionCount;
- (void)stop;

@end
