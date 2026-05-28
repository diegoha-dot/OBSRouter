#import "NDIBridge.h"
#import <Processing.NDI.Lib.h>
#import <AVFoundation/AVFoundation.h>

@implementation NDIBridge {
    NDIlib_send_instance_t _sender;
    BOOL _initialized;
    NSInteger _currentFrameRate;
}

- (BOOL)startWithName:(NSString *)name frameRate:(NSInteger)fps {
    NSLog(@"1️⃣ startWithName llamado: %@", name);
    [self stop];

    NSLog(@"2️⃣ Intentando NDIlib_initialize()...");
    if (!NDIlib_initialize()) {
        NSLog(@"❌ NDI: Failed to initialize - Error en NDIlib_initialize()");
        return NO;
    }
    NSLog(@"✅ NDIlib_initialize() OK");

    _currentFrameRate = fps;
    
    NDIlib_send_create_t sendDesc;
    memset(&sendDesc, 0, sizeof(sendDesc));
    sendDesc.p_ndi_name = [name UTF8String];
    sendDesc.p_groups = NULL;
    sendDesc.clock_video = false;
    sendDesc.clock_audio = false;

    NSLog(@"3️⃣ Intentando NDIlib_send_create()...");
    _sender = NDIlib_send_create(&sendDesc);
    if (!_sender) {
        NSLog(@"❌ NDI: Failed to create sender - Error en NDIlib_send_create()");
        NDIlib_destroy();
        return NO;
    }
    NSLog(@"✅ NDIlib_send_create() OK");

    _initialized = YES;
    NSLog(@"✅ NDI Sender iniciado: %@ a %ld fps", name, (long)fps);
    return YES;
}

- (void)sendVideoWithFrameRate:(CVPixelBufferRef)pixelBuffer frameRate:(NSInteger)fps {
    if (!_initialized || !_sender || !pixelBuffer) {
        return;
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, 0);

    void *baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer);
    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    size_t stride = CVPixelBufferGetBytesPerRow(pixelBuffer);

    if (!baseAddress) {
        CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
        return;
    }

    NDIlib_video_frame_v2_t videoFrame;
    memset(&videoFrame, 0, sizeof(videoFrame));

    videoFrame.xres = (int)width;
    videoFrame.yres = (int)height;
    videoFrame.FourCC = NDIlib_FourCC_type_BGRA;
    
    videoFrame.frame_rate_N = (int)fps;
    videoFrame.frame_rate_D = 1;
    
    if (fps == 30000) {
        videoFrame.frame_rate_N = 30000;
        videoFrame.frame_rate_D = 1001;
    } else if (fps == 60000) {
        videoFrame.frame_rate_N = 60000;
        videoFrame.frame_rate_D = 1001;
    }
    
    videoFrame.picture_aspect_ratio = (float)width / (float)height;
    videoFrame.frame_format_type = NDIlib_frame_format_type_progressive;
    videoFrame.timecode = NDIlib_send_timecode_synthesize;
    videoFrame.p_data = (uint8_t *)baseAddress;
    videoFrame.line_stride_in_bytes = (int)stride;

    NDIlib_send_send_video_v2(_sender, &videoFrame);

    CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
}

- (void)sendAudio:(AVAudioPCMBuffer *)audioBuffer
       sampleRate:(NSInteger)sampleRate
          channels:(NSInteger)channels
{
    if (!_initialized || !_sender || !audioBuffer) {
        return;
    }

    // ✅ Asegurar que el buffer tenga los datos correctos
    if (!audioBuffer.floatChannelData) {
        return;
    }

    NDIlib_audio_frame_v3_t audioFrame;
    memset(&audioFrame, 0, sizeof(audioFrame));

    audioFrame.sample_rate = (int)sampleRate;
    audioFrame.no_channels = (int)channels;
    audioFrame.no_samples = (int)audioBuffer.frameLength;
    audioFrame.timecode = NDIlib_send_timecode_synthesize;

    // ✅ Usar el formato correcto según el tipo de buffer
    if (audioBuffer.format.isInterleaved) {
        audioFrame.FourCC = NDIlib_FourCC_type_FLTP;  // Interleaved float
        audioFrame.p_data = (uint8_t *)audioBuffer.floatChannelData[0];
        audioFrame.channel_stride_in_bytes = 0;  // Interleaved no necesita stride
    } else {
        audioFrame.FourCC = NDIlib_FourCC_type_FLTP;  // Planar float
        audioFrame.p_data = (uint8_t *)audioBuffer.floatChannelData[0];
        // Para planar, cada canal está en su propio array
        audioFrame.channel_stride_in_bytes = (int)(audioBuffer.frameLength * sizeof(float));
    }

    NDIlib_send_send_audio_v3(_sender, &audioFrame);
}

- (NSInteger)connectionCount {
    if (!_initialized || !_sender) {
        return 0;
    }

    return (NSInteger)NDIlib_send_get_no_connections(_sender, 0);
}

- (void)stop {
    BOOL wasRunning = _initialized || _sender;

    if (_sender) {
        NDIlib_send_destroy(_sender);
        _sender = NULL;
    }

    if (_initialized) {
        NDIlib_destroy();
        _initialized = NO;
    }

    if (wasRunning) {
        NSLog(@"🛑 NDI detenido");
    }
}

- (void)sendVideo:(CVPixelBufferRef)pixelBuffer {
    [self sendVideoWithFrameRate:pixelBuffer frameRate:_currentFrameRate];
}

@end
