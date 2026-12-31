declare name        "VP10 Auto Vocoder";
declare version     "1.0";
declare description "10-band automatic pitch-tracking vocoder inspired by the Roland VP-330";
declare options     "[midi:off]";

import("stdfaust.lib");

//==============================================================================
//  VP10 AUTO VOCODER
//==============================================================================

//------------------------------------------------------------------------------
// USER INTERFACE
//------------------------------------------------------------------------------
carrierUI(x) = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[0]Carrier", x)));
tuneUI(x)    = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[1]Pitch Quantizer", x)));
filterUI(x)  = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[2]Input & Filter Bank", x)));
fxUI(x)      = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[0]Ensemble & Mix", x)));
outUI(x)     = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[1]Output FX", x)));
meterUI(x)   = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[2]Tracker", x)));

// Waveform Select: 0 = Sawtooth, 1 = Pulse (with slow PWM)
waveSel = carrierUI(nentry("[0]Waveform Select[style:radio{'Sawtooth':0;'Pulse':1}]", 0, 0, 1, 1)) : si.smoo;

// Chord Mode (intervals are relative to the detected vocal pitch)
chordMode = carrierUI(nentry("[1]Chord Mode[style:radio{'Off':0;'Octaves':1;'Fifth':2;'5th+Oct':3;'Major':4;'Minor':5}]", 0, 0, 5, 1)) : int;

// Consonant Noise amount
noiseAmt = carrierUI(hslider("[2]Consonant Noise[style:knob]", 0.4, 0, 1, 0.01)) : si.smoo;

// Filter Resonance (Q) of the 10-band bank
resQ = filterUI(hslider("[0]Filter Resonance (Q)[style:knob]", 6, 1, 20, 0.01)) : si.smoo;

// Input gain (feeds the modulator, pitch tracker and consonant detector; the dry path is untouched)
inGain = filterUI(hslider("[1]Input Gain[unit:dB][style:knob]", 0, -24, 24, 0.1)) : ba.db2linear : si.smoo;

// Envelope follower speed for the 10 bands
envAtt = filterUI(hslider("[2]Envelope Attack[unit:ms][style:knob]", 4, 1, 30, 0.1)) : *(0.001) : si.smoo;
envRel = filterUI(hslider("[3]Envelope Release[unit:ms][style:knob]", 40, 10, 300, 1)) : *(0.001) : si.smoo;

// Ensemble
chorusMix = fxUI(hslider("[0]Chorus Mix[style:knob]", 0.7, 0, 1, 0.01)) : si.smoo;

// Dry/Wet (0 = dry vocal only, 1 = vocoder only)
dryWet = fxUI(hslider("[1]Dry/Wet[style:knob]", 0.9, 0, 1, 0.01)) : si.smoo;

// Output level
outLevel = fxUI(hslider("[2]Output Level[unit:dB][style:knob]", 0, -24, 12, 0.1)) : ba.db2linear : si.smoo;

// Distortion: position (Off / on the vocoder output / on the carrier), drive and tone
distPos = outUI(nentry("[0]Distortion Position[style:radio{'Off':0;'Output':1;'Carrier':2}]", 0, 0, 2, 1)) : int;
drive   = outUI(hslider("[1]Drive[style:knob]", 0.3, 0, 1, 0.01)) : si.smoo;
tone    = outUI(hslider("[2]Tone[style:knob]", 0.7, 0, 1, 0.01)) : si.smoo;

// Stereo width (0% = mono, 100% = unchanged, 200% = extra wide)
width = outUI(hslider("[3]Stereo Width[unit:%][style:knob]", 100, 0, 200, 1)) : *(0.01) : si.smoo;

// Pitch read-out
pitchMeter = meterUI(hbargraph("[0]Detected Pitch[unit:Hz]", 50, 1000));
tunedMeter = meterUI(hbargraph("[1]Tuned Pitch[unit:Hz]", 50, 1000));

// Key & scale selectors
rootNote  = tuneUI(nentry("[0]Root Note[style:radio{'C':0;'C#':1;'D':2;'D#':3;'E':4;'F':5;'F#':6;'G':7;'G#':8;'A':9;'A#':10;'B':11}]", 0, 0, 11, 1)) : int;
scaleType = tuneUI(nentry("[1]Scale Type[style:radio{'Chromatic':0;'Major':1;'Minor':2;'Dorian':3;'Penta':4}]", 0, 0, 4, 1)) : int;

// Retune Speed / Glide: 0 ms = instant hard-tuned snapping, higher = smoother portamento
glideMs = tuneUI(hslider("[2]Retune Speed (Glide)[unit:ms][style:knob]", 20, 0, 500, 1)) : si.smoo;

// Tune Amount: 0 = natural detected pitch, 1 = fully snapped to the key/scale
tuneAmt = tuneUI(hslider("[3]Tune Amount[style:knob]", 1, 0, 1, 0.01)) : si.smoo;

//------------------------------------------------------------------------------
// SMALL HELPER BLOCKS
//------------------------------------------------------------------------------
fracBlk = _ <: (_, floor) : -;           // x - floor(x)
sq      = _ <: *;                        // x * x

// Sample & hold with feedback. Inputs: (trigger, value)
holdBlk = ((ro.cross(2), _) : (int, _, _) : select2) ~ _;

//------------------------------------------------------------------------------
// 10-BAND FILTER BANK (approximate VP-330 style spacing, roughly 1/2-octave+)
//------------------------------------------------------------------------------
bandFreqs   = (150, 240, 360, 530, 780, 1150, 1700, 2500, 3700, 5400);
bandFc(i)   = ba.take(i + 1, bandFreqs);
bandGain(i) = 1 + 0.3 * i;               // tilt compensation (speech and saw roll off upward)

envBlk     = abs : si.lag_ud(envAtt, envRel);
modBand(i) = fi.resonbp(bandFc(i), resQ, 1) : envBlk;
carBand(i) = fi.resonbp(bandFc(i), resQ, 1);

//------------------------------------------------------------------------------
// ZERO-CROSSING PITCH TRACKER (with Schmitt trigger + period validation)
//------------------------------------------------------------------------------
sigCond = fi.highpass(2, 60) : fi.lowpass(4, 1000);

// adaptive threshold: 35% of the local peak, never below -50 dB
thresh = abs : si.lag_ud(0.001, 0.08) : *(0.35) : max(0.003);

// (signal, threshold) -> (above +th, below -th)
hiLo = si.bus(2) <: ((_ > _), (_ < (0 - _)));

// Schmitt trigger state: inputs (hi, lo) -> 0/1 state
stateBlk = ((_, ((_ - _) : *(2))) : + : max(0) : min(1)) ~ _;

// one-sample pulse on each rising edge
riseBlk = _ <: (_, mem) : (_, (1 - _)) : *;

// samples elapsed since last rising edge
cntBlk = (((_ + 1), (1 - _)) : *) ~ _;

// rise pulse -> measured frequency (valid at the pulse instant)
fMeasBlk = cntBlk : mem : (_ + 1) : (ma.SR / _);

// inputs (rise, fMeas) -> accepted, held frequency.
// A measurement is accepted when it is within 65..1000 Hz and agrees
// (within 12%) with the previous cycle, which rejects octave glitches.
agreeBlk   = (max(1), _) : ro.cross(2) : (_ / _) : (_ - 1) : abs : (_ < 0.12);
inRangeBlk = _ <: ((_ > 65), (_ < 1000)) : *;

validate = si.bus(2)
         <: ((holdBlk : mem), si.bus(2))
         <: (ba.selector(0, 3), ba.selector(2, 3), ba.selector(2, 3), ba.selector(1, 3), ba.selector(2, 3))
         : (agreeBlk, inRangeBlk, _, _)
         : (_ * _, _, _)
         : (_ * _, _)
         : holdBlk;

pitchTrack = sigCond <: (_, thresh)
           : hiLo
           : stateBlk
           : riseBlk
           <: (_, fMeasBlk)
           : validate
           : max(70)
           : si.smooth(ba.tau2pole(0.015));

//------------------------------------------------------------------------------
// CONSONANT DETECTOR (high-frequency vs low-frequency energy ratio)
//------------------------------------------------------------------------------
hfEnv = fi.highpass(2, 4500) : abs : si.lag_ud(0.002, 0.03);
lfEnv = fi.lowpass(2, 1200)  : abs : si.lag_ud(0.004, 0.05);

consGate = _ <: (hfEnv, lfEnv)
         <: (ba.selector(0, 2), +)
         : (_, (_ + 0.00001))
         : /
         : (_ - 0.3)
         : *(4)
         : max(0)
         : min(1)
         : si.smooth(ba.tau2pole(0.005));

//------------------------------------------------------------------------------
// KEY / SCALE PITCH QUANTIZER + GLIDE
//   Hz -> fractional MIDI note -> nearest in-key MIDI note -> glide -> Hz
//------------------------------------------------------------------------------
hz2midi = (_ / 440) : log : (_ / log(2)) : *(12) : (_ + 69);
midi2hz = (_ - 69) : (_ / 12) : (2.0 ^ _) : *(440);

// Scale masks, 12 flags per scale, index = scale*12 + semitones above the root.
// Rows: Chromatic, Major, Minor (natural), Dorian, Pentatonic (major)
maskWf = waveform{
    1,1,1,1,1,1,1,1,1,1,1,1,
    1,0,1,0,1,1,0,1,0,1,0,1,
    1,0,1,1,0,1,0,1,1,0,1,0,
    1,0,1,1,0,1,0,1,0,1,1,0,
    1,0,1,0,1,0,0,1,0,1,0,0
};

// integer MIDI note k -> 1 if it belongs to the chosen key/scale, else 0
validBlk = (_ - rootNote) : int : (_ % 12) : (_ + scaleType * 12) : (maskWf, _) : rdtable;

// (n, k) -> (distance from n to k, plus a big penalty if k is outside the scale)
costBlk = si.bus(2)
        <: (((_ - _) : abs), (ba.selector(1, 2) : validBlk : (1 - _) : *(1000)))
        : +;

// candidate k = floor(n) + jj  ->  (cost, k)
cand(jj) = _ <: (_, (floor : (_ + jj))) <: (costBlk, ba.selector(1, 2));

// (cost1, k1, cost2, k2) -> the cheaper of the two (ties keep the lower note)
best = si.bus(4)
     <: (((ba.selector(0, 4), ba.selector(2, 4)) : min),
         (((ba.selector(2, 4) < ba.selector(0, 4)), ba.selector(1, 4), ba.selector(3, 4)) : select2));

// fractional MIDI note -> nearest valid MIDI note (searches floor(n)-2 .. floor(n)+3)
quantize = (_ <: par(j, 6, cand(j - 2)))
         : (best, si.bus(8))
         : (best, si.bus(6))
         : (best, si.bus(4))
         : (best, si.bus(2))
         : best
         : (!, _);

// glide in the MIDI (log-frequency) domain; 0 ms = instant
glideTau  = glideMs * 0.001;
glidePole = select2(glideTau > 0.0005, 0, ba.tau2pole(max(glideTau, 0.0005)));
glideBlk  = si.smooth(glidePole);

// blend (in MIDI note units) between the natural pitch and the snapped pitch
tuner = hz2midi
      <: (_, quantize)
      : (*(1 - tuneAmt), *(tuneAmt))
      :> _
      : glideBlk
      : midi2hz;

//------------------------------------------------------------------------------
// CARRIER: band-limited (polyBLEP) saw / PWM pulse, chord voices, noise
//------------------------------------------------------------------------------
// polyBLEP residual, branch-free. Inputs: (phase t, increment dt)
blep = si.bus(2) <: (blepEnd, blepStart) : -
with {
    blepEnd   = ((_ - 1), _) : / : max(-1) : (_ + 1) : sq;       // (max((t-1)/dt,-1)+1)^2
    blepStart = / : min(1) : (1 - _) : sq;                        // (1-min(t/dt,1))^2
