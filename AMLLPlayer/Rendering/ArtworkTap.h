#pragma once
#include <stdint.h>
#include <MediaToolbox/MediaToolbox.h>

MTAudioProcessingTapRef _Nullable ArtworkCreateTap(uint64_t generation) CF_RETURNS_RETAINED;
void ArtworkSetGeneration(uint64_t generation);
double ArtworkReadBlock(float * _Nonnull output);
