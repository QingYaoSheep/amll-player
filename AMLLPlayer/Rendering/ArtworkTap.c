#include "ArtworkTap.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <os/lock.h>

// The player can overlap old and new item callbacks. Never block its audio thread.
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static struct { float pcm[2048]; double hz; } blocks[32];
static unsigned head, tail, offset;
static uint64_t current;
typedef struct { uint64_t generation; double hz; } Tap;

void ArtworkSetGeneration(uint64_t generation) {
    os_unfair_lock_lock(&lock);
    head = tail = offset = 0;
    current = generation;
    os_unfair_lock_unlock(&lock);
}

double ArtworkReadBlock(float *output) {
    double rate = 0;
    os_unfair_lock_lock(&lock);
    if (tail != head) {
        rate = blocks[tail].hz;
        memcpy(output, blocks[tail].pcm, sizeof(blocks[tail].pcm));
        tail = (tail + 1) % 32;
    }
    os_unfair_lock_unlock(&lock);
    return rate;
}

static void setup(MTAudioProcessingTapRef tap, void *info, void **storage) { *storage = info; }
static void finish(MTAudioProcessingTapRef tap) { free(MTAudioProcessingTapGetStorage(tap)); }
static void prepare(MTAudioProcessingTapRef tap, CMItemCount frames, const AudioStreamBasicDescription *f) {
    Tap *t = MTAudioProcessingTapGetStorage(tap);
    t->hz = (f->mFormatID == kAudioFormatLinearPCM && f->mBitsPerChannel == 32 &&
             (f->mFormatFlags & kAudioFormatFlagIsFloat)) ? f->mSampleRate : 0;
}
static void process(MTAudioProcessingTapRef tap, CMItemCount frames, MTAudioProcessingTapFlags flags,
                    AudioBufferList *list, CMItemCount *out, MTAudioProcessingTapFlags *flagsOut) {
    if (MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, NULL, out)) { *out = 0; return; }
    Tap *t = MTAudioProcessingTapGetStorage(tap);
    if (!t->hz || !list->mNumberBuffers || !os_unfair_lock_trylock(&lock)) return;
    if (current != t->generation) goto done;
    unsigned channels = 0;
    for (unsigned b = 0; b < list->mNumberBuffers; ++b) {
        AudioBuffer buffer = list->mBuffers[b];
        if (!buffer.mData || buffer.mDataByteSize < *out * buffer.mNumberChannels * sizeof(float)) goto done;
        channels += buffer.mNumberChannels;
    }
    if (!channels) goto done;
    if (*flagsOut & kMTAudioProcessingTapFlag_StartOfStream) offset = 0;
    for (CMItemCount i = 0; i < *out; ++i) {
        float sum = 0;
        for (unsigned b = 0; b < list->mNumberBuffers; ++b) {
            AudioBuffer buffer = list->mBuffers[b];
            const float *p = (float *)buffer.mData + i * buffer.mNumberChannels;
            for (unsigned j = 0; j < buffer.mNumberChannels; ++j) sum += p[j];
        }
        blocks[head].pcm[offset++] = sum / channels;
        if (offset == 2048) {
            blocks[head].hz = t->hz;
            offset = 0;
            head = (head + 1) % 32;
            if (head == tail) tail = (tail + 1) % 32;
        }
    }
done:
    os_unfair_lock_unlock(&lock);
}

MTAudioProcessingTapRef ArtworkCreateTap(uint64_t generation) {
    Tap *t = calloc(1, sizeof(Tap));
    if (!t) return NULL;
    t->generation = generation;
    MTAudioProcessingTapCallbacks callbacks = {0,t,setup,finish,prepare,NULL,process};
    MTAudioProcessingTapRef result = NULL;
    if (MTAudioProcessingTapCreate(NULL,&callbacks,kMTAudioProcessingTapCreationFlag_PostEffects,&result)) {
        free(t);
        return NULL;
    }
    return result;
}
