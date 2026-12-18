#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <math.h>

static void (*orig_installTap)(id, SEL, AVAudioNodeBus, AVAudioFrameCount, AVAudioFormat *, AVAudioNodeTapBlock);

static void hook_installTap(id self, SEL _cmd, AVAudioNodeBus bus, AVAudioFrameCount bufferSize, AVAudioFormat *format, AVAudioNodeTapBlock tapBlock) {
    if (!tapBlock || ![self isKindOfClass:[AVAudioInputNode class]]) {
        orig_installTap(self, _cmd, bus, bufferSize, format, tapBlock);
        return;
    }

    __block float hpPrevX0 = 0.0f, hpPrevY0 = 0.0f, lpPrev0 = 0.0f;
    __block float hpPrevX1 = 0.0f, hpPrevY1 = 0.0f, lpPrev1 = 0.0f;
    __block float env = 0.15f;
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
                float hp = 0.98f * (hpPrevY0 + x - hpPrevX0);
                hpPrevX0 = x;
                hpPrevY0 = hp;
                lpPrev0 += 0.70f * (hp - lpPrev0);
                c0[i] = lpPrev0;
                sumSq += (double)lpPrev0 * (double)lpPrev0;

                if (c1) {
                    float x1 = c1[i];
                    float hp1 = 0.98f * (hpPrevY1 + x1 - hpPrevX1);
                    hpPrevX1 = x1;
                    hpPrevY1 = hp1;
                    lpPrev1 += 0.70f * (hp1 - lpPrev1);
                    c1[i] = lpPrev1;
                }
            }

            float rms = sqrtf((float)(sumSq / (double)n));
            int sr = (int)buffer.format.sampleRate;
            if (sr < 8000) sr = 48000;
            if (rms > 0.005f) {
                holdFrames = sr / 3;
            } else if (holdFrames > 0) {
                holdFrames -= (int)n;
                if (holdFrames < 0) holdFrames = 0;
            }

            float target = (holdFrames > 0) ? 1.0f : 0.15f;
            float coeff = (target > env) ? 0.05f : 0.003f;

            for (AVAudioFrameCount i = 0; i < n; i++) {
                env += (target - env) * coeff;
                c0[i] = tanhf(c0[i] * env * 0.72f);
                if (c1) {
                    c1[i] = tanhf(c1[i] * env * 0.72f);
                }
            }
        }
        tapBlock(buffer, when);
    };

    orig_installTap(self, _cmd, bus, bufferSize, format, wrappedBlock);
}

__attribute__((constructor))
static void gtav_micfix_init(void) {
    Method m = class_getInstanceMethod([AVAudioNode class], @selector(installTapOnBus:bufferSize:format:block:));
    if (m) {
        orig_installTap = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)hook_installTap);
    }
}
