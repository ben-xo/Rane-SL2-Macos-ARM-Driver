/* SL2Mix.h: the SL 2's sample format, for the shared plugin/engine/samples.h (its samples both ways, and what the
   driver does to the clients' mix). SL2Device.m and the mix test (tools/test-mix.c, make mixtest) include this, so
   the format is set here only. The SL 2's samples are 32-bit integers, the 24 bits of audio in the top three bytes
   (docs/SL2-AUDIO-ENGINE.md). */
#pragma once
#define SAMPLE_FORMAT SAMPLE_S32
#include "engine/samples.h"
