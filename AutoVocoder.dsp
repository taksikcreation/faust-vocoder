declare name        "VP10 Auto Vocoder";
declare version     "1.0";
declare description "10-band automatic pitch-tracking vocoder inspired by the Roland VP-330";
declare options     "[midi:off]";

import("stdfaust.lib");

//------------------------------------------------------------------------------
// USER INTERFACE
//------------------------------------------------------------------------------
carrierUI(x) = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[0]Carrier", x)));
tuneUI(x)    = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[1]Pitch Quantizer", x)));
filterUI(x)  = vgroup("VP10 Auto Vocoder", hgroup("[0]Voice",  vgroup("[2]Input & Filter Bank", x)));
fxUI(x)      = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[0]Ensemble & Mix", x)));
outUI(x)     = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[1]Output FX", x)));
meterUI(x)   = vgroup("VP10 Auto Vocoder", hgroup("[1]Output", vgroup("[2]Tracker", x)));

waveSel   = carrierUI(nentry("[0]Waveform Select[style:radio{'Sawtooth':0;'Pulse':1}]", 0, 0, 1, 1)) : si.smoo;
chordMode = carrierUI(nentry("[1]Chord Mode[style:radio{'Off':0;'Octaves':1;'Fifth':2;'5th+Oct':3;'Major':4;'Minor':5}]", 0, 0, 5, 1)) : int;
noiseAmt  = carrierUI(hslider("[2]Consonant Noise[style:knob]", 0.4, 0, 1, 0.01)) : si.smoo;

resQ   = filterUI(hslider("[0]Filter Resonance (Q)[style:knob]", 6, 1, 20, 0.01)) : si.smoo;
inGain = filterUI(hslider("[1]Input Gain[unit:dB][style:knob]", 0, -24, 24, 0.1)) : ba.db2linear : si.smoo;
envAtt = filterUI(hslider("[2]Envelope Attack[unit:ms][style:knob]", 4, 1, 30, 0.1)) : *(0.001) : si.smoo;
envRel = filterUI(hslider("[3]Envelope Release[unit:ms][style:knob]", 40, 10, 300, 1)) : *(0.001) : si.smoo;

chorusMix = fxUI(hslider("[0]Chorus Mix[style:knob]", 0.7, 0, 1, 0.01)) : si.smoo;
dryWet    = fxUI(hslider("[1]Dry/Wet[style:knob]", 0.9, 0, 1, 0.01)) : si.smoo;
outLevel  = fxUI(hslider("[2]Output Level[unit:dB][style:knob]", 0, -24, 12, 0.1)) : ba.db2linear : si.smoo;

distPos = outUI(nentry("[0]Distortion Position[style:radio{'Off':0;'Output':1;'Carrier':2}]", 0, 0, 2, 1)) : int;
drive   = outUI(hslider("[1]Drive[style:knob]", 0.3, 0, 1, 0.01)) : si.smoo;
tone    = outUI(hslider("[2]Tone[style:knob]", 0.7, 0, 1, 0.01)) : si.smoo;
width   = outUI(hslider("[3]Stereo Width[unit:%][style:knob]", 100, 0, 200, 1)) : *(0.01) : si.smoo;

pitchMeter = meterUI(hbargraph("[0]Detected Pitch[unit:Hz]", 50, 1000));
tunedMeter = meterUI(hbargraph("[1]Tuned Pitch[unit:Hz]", 50, 1000));

rootNote  = tuneUI(nentry("[0]Root Note[style:radio{'C':0;'C#':1;'D':2;'D#':3;'E':4;'F':5;'F#':6;'G':7;'G#':8;'A':9;'A#':10;'B':11}]", 0, 0, 11, 1)) : int;
scaleType = tuneUI(nentry("[1]Scale Type[style:radio{'Chromatic':0;'Major':1;'Minor':2;'Dorian':3;'Penta':4}]", 0, 0, 4, 1)) : int;
glideMs   = tuneUI(hslider("[2]Retune Speed (Glide)[unit:ms][style:knob]", 20, 0, 500, 1)) : si.smoo;
tuneAmt   = tuneUI(hslider("[3]Tune Amount[style:knob]", 1, 0, 1, 0.01)) : si.smoo;

//------------------------------------------------------------------------------
// SMALL HELPER BLOCKS
//------------------------------------------------------------------------------
fracBlk = _ <: (_, floor) : -;
sq      = _ <: *;
holdBlk = ((ro.cross(2), _) : (int, _, _) : select2) ~ _;

//------------------------------------------------------------------------------
// 10-BAND FILTER BANK
//------------------------------------------------------------------------------
bandFreqs   = (150, 240, 360, 530, 780, 1150, 1700, 2500, 3700, 5400);
bandFc(i)   = ba.take(i + 1, bandFreqs);
bandGain(i) = 1 + 0.3 * i;

envBlk     = abs : si.lag_ud(envAtt, envRel);
modBand(i) = fi.resonbp(bandFc(i), resQ, 1) : envBlk;
carBand(i) = fi.resonbp(bandFc(i), resQ, 1);

//------------------------------------------------------------------------------
// ZERO-CROSSING PITCH TRACKER
//------------------------------------------------------------------------------
sigCond    = fi.highpass(2, 60) : fi.lowpass(4, 1000);
thresh     = abs : si.lag_ud(0.001, 0.08) : *(0.35) : max(0.003);
hiLo       = si.bus(2) <: ((_ > _), (_ < (0 - _)));
stateBlk   = ((_, ((_ - _) : *(2))) : + : max(0) : min(1)) ~ _;
riseBlk    = _ <: (_, mem) : (_, (1 - _)) : *;
cntBlk     = (((_ + 1), (1 - _)) : *) ~ _;
fMeasBlk   = cntBlk : mem : (_ + 1) : (ma.SR / _);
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
// CONSONANT DETECTOR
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
//------------------------------------------------------------------------------
hz2midi = (_ / 440) : log : (_ / log(2)) : *(12) : (_ + 69);
midi2hz = (_ - 69) : (_ / 12) : (2.0 ^ _) : *(440);

maskWf = waveform{
    1,1,1,1,1,1,1,1,1,1,1,1,
    1,0,1,0,1,1,0,1,0,1,0,1,
    1,0,1,1,0,1,0,1,1,0,1,0,
    1,0,1,1,0,1,0,1,0,1,1,0,
    1,0,1,0,1,0,0,1,0,1,0,0
};

validBlk = (_ - rootNote) : int : (_ % 12) : (_ + scaleType * 12) : (maskWf, _) : rdtable;

costBlk = si.bus(2)
        <: (((_ - _) : abs), (ba.selector(1, 2) : validBlk : (1 - _) : *(1000)))
        : +;

cand(jj) = _ <: (_, (floor : (_ + jj))) <: (costBlk, ba.selector(1, 2));

best = si.bus(4)
     <: (((ba.selector(0, 4), ba.selector(2, 4)) : min),
         (((ba.selector(2, 4) < ba.selector(0, 4)), ba.selector(1, 4), ba.selector(3, 4)) : select2));

quantize = (_ <: par(j, 6, cand(j - 2)))
         : (best, si.bus(8))
         : (best, si.bus(6))
         : (best, si.bus(4))
         : (best, si.bus(2))
         : best
         : (!, _);

glideTau  = glideMs * 0.001;
glidePole = select2(glideTau > 0.0005, 0, ba.tau2pole(max(glideTau, 0.0005)));
glideBlk  = si.smooth(glidePole);

tuner = hz2midi
      <: (_, quantize)
      : (*(1 - tuneAmt), *(tuneAmt))
      :> _
      : glideBlk
      : midi2hz;

//------------------------------------------------------------------------------
// CARRIER
//------------------------------------------------------------------------------
blep = si.bus(2) <: (blepEnd, blepStart) : -
with {
    blepEnd   = ((_ - 1), _) : / : max(-1) : (_ + 1) : sq;
    blepStart = / : min(1) : (1 - _) : sq;
};

sawBL   = si.bus(2) <: ((ba.selector(0, 2) : *(2) : (_ - 1)), blep) : -;
pwm     = 0.5 + 0.3 * os.osc(0.8);
pulseBL = si.bus(2) <: (sawBL, shifted) : (_ - _) : *(0.5)
with {
    shifted = si.bus(2) <: ((ba.selector(0, 2) : (_ + pwm) : fracBlk), ba.selector(1, 2)) : sawBL;
};

phasorBlk = (_ / ma.SR) : ((+ : fracBlk) ~ _);

voiceOsc = _ <: (phasorBlk, (_ / ma.SR))
         : (si.bus(2) <: (sawBL, pulseBL))
         : (_ * (1 - waveSel), _ * waveSel)
         :> _;

semi2 = (0, 12, 7, 7, 4, 3)   : ba.selectn(6, chordMode) : si.smoo;
semi3 = (0, -12, 0, 12, 7, 7) : ba.selectn(6, chordMode) : si.smoo;
semi4 = (0, 0, 0, 0, 12, 12)  : ba.selectn(6, chordMode) : si.smoo;
on2   = (0, 1, 1, 1, 1, 1)    : ba.selectn(6, chordMode) : si.smoo;
on3   = (0, 1, 0, 1, 1, 1)    : ba.selectn(6, chordMode) : si.smoo;
on4   = (0, 0, 0, 0, 1, 1)    : ba.selectn(6, chordMode) : si.smoo;

chordNorm = 1 / sqrt(1 + on2 + on3 + on4);

voicesBlk = (_ <: (v1, v2, v3, v4) :> _) : *(chordNorm)
with {
    v1 = voiceOsc;
    v2 = *(ba.semi2ratio(semi2 + 0.05)) : voiceOsc : *(on2);
    v3 = *(ba.semi2ratio(semi3 - 0.05)) : voiceOsc : *(on3);
    v4 = *(ba.semi2ratio(semi4 + 0.03)) : voiceOsc : *(on4);
};

noiseSrc = no.noise : fi.highpass(2, 3000);
noiseBlk = (noiseSrc, (_ * (noiseAmt * 1.5))) : *;

carrier = _ <: ((pitchTrack : pitchMeter : tuner : tunedMeter), consGate) : (voicesBlk, noiseBlk) :> _;

//------------------------------------------------------------------------------
// VOCODER CORE
//------------------------------------------------------------------------------
makeup       = 12 * sqrt(resQ / 6);
modBands     = _ <: par(i, 10, modBand(i));
carrierBands = (carrier : distCarrier) <: par(i, 10, carBand(i));

vocoderCore = _ <: (modBands, carrierBands)
            : ro.interleave(10, 2)
            : par(i, 10, (* : *(bandGain(i))))
            :> _
            : *(makeup);

//------------------------------------------------------------------------------
// BBD-STYLE STEREO ENSEMBLE
//------------------------------------------------------------------------------
ph0(f)       = (f / ma.SR) : ((+ : fracBlk) ~ _);
lfoSin(f, p) = sin(2 * ma.PI * (ph0(f) + p));
tapDelay(k)  = ma.SR * (0.0065 + 0.0030 * lfoSin(0.55, k / 3) + 0.0005 * lfoSin(6.2, k / 3));
bbdTap(k)    = de.fdelay(4096, tapDelay(k)) : fi.lowpass(2, 5500);
bbdIn        = fi.lowpass(2, 7500) : *(1.4) : ma.tanh : *(0.7);

ensemble = bbdIn
         <: (bbdTap(0), bbdTap(1), bbdTap(2))
         <: (ba.selector(0, 3), ba.selector(1, 3), ba.selector(1, 3), ba.selector(2, 3))
         : (*(0.85), *(0.5), *(0.5), *(0.85))
         : (+, +);

chorusStage = _ <: (_, ensemble)
            : (*(1 - chorusMix), *(chorusMix), *(chorusMix))
