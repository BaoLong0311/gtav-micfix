#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

static BOOL (*orig_setCatModeOpt)(id, SEL, AVAudioSessionCategory, AVAudioSessionMode, AVAudioSessionCategoryOptions, NSError **);
static void (*orig_installTap)(id, SEL, AVAudioNodeBus, AVAudioFrameCount, AVAudioFormat *, AVAudioNodeTapBlock);

static BOOL hook_setCatModeOpt(id self, SEL _cmd, AVAudioSessionCategory cat, AVAudioSessionMode mode, AVAudioSessionCategoryOptions opts, NSError **err) {
    BOOL isRec = [cat isEqualToString:AVAudioSessionCategoryPlayAndRecord];
    if (isRec) {
        mode = AVAudioSessionModeVoiceChat;
        opts |= (AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth);
    }
    BOOL ok = orig_setCatModeOpt(self, _cmd, cat, mode, opts, err);
    if (ok && isRec) {
        AVAudioSession *session = (AVAudioSession *)self;
        if (session.isInputGainSettable) {
            [session setInputGain:0.75f error:nil];
        }
    }
    return ok;
}

static void hook_installTap(id self, SEL _cmd, AVAudioNodeBus bus, AVAudioFrameCount bufferSize, AVAudioFormat *format, AVAudioNodeTapBlock tapBlock) {
    if (!tapBlock || ![self isKindOfClass:[AVAudioInputNode class]]) {
        orig_installTap(self, _cmd, bus, bufferSize, format, tapBlock);
        return;
    }

    __block float prevX0 = 0.0f, prevY0 = 0.0f;
    __block float prevX1 = 0.0f, prevY1 = 0.0f;
    __block float env = 0.0f;
    __block int holdFrames = 0;

    AVAudioNodeTapBlock wrappedBlock = ^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
        if (buffer && buffer.floatChannelData && buffer.frameLength > 0 && buffer.format.channelCount > 0) {
            AVAudioFrameCount n = buffer.frameLength;
            AVAudioChannelCount chCount = buffer.format.channelCount;
            float *c0 = buffer.floatChannelData[0];
            float *c1 = (chCount > 1) ? buffer.floatChannelData[1] : NULL;

            double sumSq = 0.0;
            for (AVAudioFrameCount i = 0; i < n; i++) {
                float x = c0[i];
                float y = 0.985f * (prevY0 + x - prevX0);
                prevX0 = x;
                prevY0 = y;
                c0[i] = y;
                sumSq += (double)y * (double)y;
                if (c1) {
                    float x1 = c1[i];
                    float y1 = 0.985f * (prevY1 + x1 - prevX1);
                    prevX1 = x1;
                    prevY1 = y1;
                    c1[i] = y1;
                }
            }

            float rms = sqrtf((float)(sumSq / (double)n));
            int sr = (int)buffer.format.sampleRate;
            if (sr < 8000) sr = 48000;
            if (rms > 0.014f) {
                holdFrames = sr / 4;
            } else if (holdFrames > 0) {
                holdFrames -= (int)n;
                if (holdFrames < 0) holdFrames = 0;
            }
            float target = (holdFrames > 0) ? 1.0f : 0.0f;
            float coeff = (target > env) ? 0.02f : 0.002f;

            for (AVAudioFrameCount i = 0; i < n; i++) {
                env += (target - env) * coeff;
                c0[i] = tanhf(c0[i] * env * 0.85f);
                if (c1) {
                    c1[i] = tanhf(c1[i] * env * 0.85f);
                }
            }
        }
        tapBlock(buffer, when);
    };

    orig_installTap(self, _cmd, bus, bufferSize, format, wrappedBlock);
}

__attribute__((constructor))
static void gtav_micfix_init(void) {
    Method m1 = class_getInstanceMethod([AVAudioSession class], @selector(setCategory:mode:options:error:));
    if (m1) {
        orig_setCatModeOpt = (void *)method_getImplementation(m1);
        method_setImplementation(m1, (IMP)hook_setCatModeOpt);
    }
    Method m2 = class_getInstanceMethod([AVAudioNode class], @selector(installTapOnBus:bufferSize:format:block:));
    if (m2) {
        orig_installTap = (void *)method_getImplementation(m2);
        method_setImplementation(m2, (IMP)hook_installTap);
    }
}
