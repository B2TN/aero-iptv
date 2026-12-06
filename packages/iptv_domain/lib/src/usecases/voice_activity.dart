import 'dart:typed_data';

// Détecteur de voix de WebRTC (common_audio/vad), réécrit en Dart.
//
// Copyright (c) 2011, The WebRTC project authors. All rights reserved.
// Licence BSD à trois clauses : voir docs/THIRD_PARTY_LICENSES.md, et son
// texte complet dans app/assets/licenses/WebRTC-BSD.txt.
//
// Le calcul reste celui de l'original, en entiers 16 et 32 bits : chaque
// troncature du C est reproduite, pour décider exactement comme lui.

/// Fréquence d'échantillonnage attendue.
const int voiceSampleRate = 8000;

/// Échantillons d'une trame de 10 ms à 8 kHz.
const int voiceFrameSamples = 80;

const int _channels = 6;
const int _minEnergy = 10;

// vad_core.c
const List<int> _spectrumWeight = [6, 8, 10, 12, 14, 16];
const int _noiseUpdateConst = 655;
const int _speechUpdateConst = 6554;
const int _backEta = 154;
const List<int> _minimumDifference = [544, 544, 576, 576, 576, 576];
const List<int> _maximumSpeech = [11392, 11392, 11520, 11520, 11520, 11520];
const List<int> _minimumMean = [640, 768];
const List<int> _maximumNoise = [9216, 9088, 8960, 8832, 8704, 8576];
const List<int> _noiseDataWeights = [
  34, 62, 72, 66, 53, 25, 94, 66, 56, 62, 75, 103, //
];
const List<int> _speechDataWeights = [
  48, 82, 45, 87, 50, 47, 80, 46, 83, 41, 78, 81, //
];
const List<int> _noiseDataMeans = [
  6738, 4892, 7065, 6715, 6771, 3369, 7646, 3863, 7820, 7266, 5020, 4362, //
];
const List<int> _speechDataMeans = [
  8306,
  10085,
  10078,
  11823,
  11843,
  6309,
  9473,
  9571,
  10879,
  7581,
  8180,
  7483,
];
const List<int> _noiseDataStds = [
  378, 1064, 493, 582, 688, 593, 474, 697, 475, 688, 421, 455, //
];
const List<int> _speechDataStds = [
  555, 505, 567, 524, 585, 1231, 509, 828, 492, 1540, 1079, 850, //
];
const int _maxSpeechFrames = 6;
const int _minStd = 384;

/// Seuils des trames de 10 ms pour chaque mode : prolongations après la voix,
/// seuil par bande et seuil global.
const List<(int, int, int, int)> _modes = [
  (8, 14, 24, 57),
  (8, 14, 37, 100),
  (6, 9, 82, 285),
  (6, 9, 94, 1100),
];

// vad_gmm.c
const int _compVar = 22005;
const int _log2Exp = 5909;

// vad_filterbank.c
const int _logConst = 24660;
const int _logEnergyIntPart = 14336;
const List<int> _hpZeroCoefs = [6631, -13262, 6631];
const List<int> _hpPoleCoefs = [16384, -7756, 5620];
const int _allPassUpper = 20972;
const int _allPassLower = 5571;
const List<int> _offsetVector = [368, 368, 272, 176, 176, 176];

// vad_sp.c
const int _smoothingDown = 6553;
const int _smoothingUp = 32439;

int _s16(int value) => value.toSigned(16);
int _s32(int value) => value.toSigned(32);

/// Zéros en tête d'un entier positif de 32 bits.
int _clz32(int value) => value == 0 ? 32 : 32 - value.bitLength;

int _normW32(int value) =>
    value == 0 ? 0 : _clz32(value < 0 ? ~value : value) - 1;

int _normU32(int value) => value == 0 ? 0 : _clz32(value);

int _divW32W16(int num, int den) => den == 0 ? 0x7FFFFFFF : num ~/ den;

/// Dit, trame de 10 ms après trame, si quelqu'un parle.
///
/// Le détecteur apprend le bruit de fond au fil du son : il faut lui donner
/// les trames dans l'ordre, sans en sauter.
final class VoiceDetector {
  /// [mode] va de 0 (tout ce qui ressemble à de la voix) à 3 (seulement ce
  /// qui en est sûrement).
  VoiceDetector({int mode = 3}) : _mode = _modes[mode] {
    _noiseMeans.setAll(0, _noiseDataMeans);
    _speechMeans.setAll(0, _speechDataMeans);
    _noiseStds.setAll(0, _noiseDataStds);
    _speechStds.setAll(0, _speechDataStds);
    _lowValues.fillRange(0, _lowValues.length, 10000);
    _meanValue.fillRange(0, _channels, 1600);
  }

  final (int, int, int, int) _mode;
  final Int16List _noiseMeans = Int16List(12);
  final Int16List _speechMeans = Int16List(12);
  final Int16List _noiseStds = Int16List(12);
  final Int16List _speechStds = Int16List(12);
  int _frameCounter = 0;
  int _overHang = 0;
  int _numOfSpeech = 0;
  final Int16List _ages = Int16List(16 * _channels);
  final Int16List _lowValues = Int16List(16 * _channels);
  final Int16List _meanValue = Int16List(_channels);
  final Int16List _upperState = Int16List(5);
  final Int16List _lowerState = Int16List(5);
  final Int16List _hpState = Int16List(4);

  // Mémoire de travail, réutilisée d'une trame à l'autre.
  final Int16List _frame = Int16List(voiceFrameSamples);
  final Int16List _features = Int16List(_channels);
  final Int16List _hp120 = Int16List(120);
  final Int16List _lp120 = Int16List(120);
  final Int16List _hp60 = Int16List(60);
  final Int16List _lp60 = Int16List(60);
  final Int16List _deltaN = Int16List(12);
  final Int16List _deltaS = Int16List(12);
  final Int16List _ngprvec = Int16List(12);
  final Int16List _sgprvec = Int16List(12);
  int _totalEnergy = 0;

  /// [samples] : une trame de [voiceFrameSamples] échantillons à 8 kHz, lue
  /// à partir de [start].
  bool isSpeech(Int16List samples, [int start = 0]) {
    for (var i = 0; i < voiceFrameSamples; i++) {
      // -32768 n'a pas d'opposé sur 16 bits : l'original le suppose absent.
      final sample = samples[start + i];
      _frame[i] = sample == -32768 ? -32767 : sample;
    }
    final power = _calculateFeatures();
    return _gmmProbability(power) > 0;
  }

  int _calculateFeatures() {
    _totalEnergy = 0;
    final features = _features;
    // 0–4000 Hz coupé à 2000 Hz.
    _splitFilter(_frame, voiceFrameSamples, 0, _hp120, _lp120);
    // 2000–4000 Hz coupé à 3000 Hz.
    _splitFilter(_hp120, 40, 1, _hp60, _lp60);
    features[5] = _logOfEnergy(_hp60, 20, _offsetVector[5]);
    features[4] = _logOfEnergy(_lp60, 20, _offsetVector[4]);
    // 0–2000 Hz coupé à 1000 Hz.
    _splitFilter(_lp120, 40, 2, _hp60, _lp60);
    features[3] = _logOfEnergy(_hp60, 20, _offsetVector[3]);
    // 0–1000 Hz coupé à 500 Hz.
    _splitFilter(_lp60, 20, 3, _hp120, _lp120);
    features[2] = _logOfEnergy(_hp120, 10, _offsetVector[2]);
    // 0–500 Hz coupé à 250 Hz.
    _splitFilter(_lp120, 10, 4, _hp60, _lp60);
    features[1] = _logOfEnergy(_hp60, 5, _offsetVector[1]);
    // 80–250 Hz.
    _highPassFilter(_lp60, 5, _hp120);
    features[0] = _logOfEnergy(_hp120, 5, _offsetVector[0]);
    return _totalEnergy;
  }

  void _highPassFilter(Int16List input, int length, Int16List output) {
    final state = _hpState;
    for (var i = 0; i < length; i++) {
      var tmp32 =
          _hpZeroCoefs[0] * input[i] +
          _hpZeroCoefs[1] * state[0] +
          _hpZeroCoefs[2] * state[1];
      state[1] = state[0];
      state[0] = input[i];
      tmp32 -= _hpPoleCoefs[1] * state[2];
      tmp32 -= _hpPoleCoefs[2] * state[3];
      state[3] = state[2];
      state[2] = _s32(tmp32) >> 14;
      output[i] = state[2];
    }
  }

  static void _allPassFilter(
    Int16List input,
    int first,
    int length,
    int coefficient,
    Int16List states,
    int band,
    Int16List output,
  ) {
    var state32 = states[band] * 65536;
    var index = first;
    for (var i = 0; i < length; i++) {
      final tmp32 = _s32(state32 + coefficient * input[index]);
      final tmp16 = _s16(tmp32 >> 16);
      output[i] = tmp16;
      state32 = _s32(input[index] * 16384 - coefficient * tmp16);
      state32 = _s32(state32 * 2);
      index += 2;
    }
    states[band] = state32 >> 16;
  }

  void _splitFilter(
    Int16List input,
    int length,
    int band,
    Int16List high,
    Int16List low,
  ) {
    final half = length >> 1;
    _allPassFilter(input, 0, half, _allPassUpper, _upperState, band, high);
    _allPassFilter(input, 1, half, _allPassLower, _lowerState, band, low);
    for (var i = 0; i < half; i++) {
      final upper = high[i];
      high[i] = upper - low[i];
      low[i] = low[i] + upper;
    }
  }

  int _logOfEnergy(Int16List data, int length, int offset) {
    var maximum = 0;
    for (var i = 0; i < length; i++) {
      final magnitude = data[i].abs();
      if (magnitude > maximum) maximum = magnitude;
    }
    final bits = 32 - _clz32(length);
    final norm = _normW32(maximum * maximum);
    final scaling = maximum == 0 ? 0 : (norm > bits ? 0 : bits - norm);
    var energy = 0;
    for (var i = 0; i < length; i++) {
      energy += (data[i] * data[i]) >> scaling;
    }
    energy &= 0xFFFFFFFF;
    if (energy == 0) return offset;

    var rshifts = scaling;
    final normalizing = 17 - _normU32(energy);
    rshifts += normalizing;
    energy = normalizing < 0
        ? (energy << -normalizing) & 0xFFFFFFFF
        : energy >> normalizing;
    final log2Energy = _s16(_logEnergyIntPart + ((energy & 0x3FFF) >> 4));
    var logEnergy = _s16(
      ((_logConst * log2Energy) >> 19) + ((rshifts * _logConst) >> 9),
    );
    if (logEnergy < 0) logEnergy = 0;
    logEnergy = _s16(logEnergy + offset);

    if (_totalEnergy <= _minEnergy) {
      _totalEnergy = rshifts >= 0
          ? _s16(_totalEnergy + _minEnergy + 1)
          : _s16(_totalEnergy + _s16(energy >> -rshifts));
    }
    return logEnergy;
  }

  /// Probabilité gaussienne en Q20 ; écrit (x - m) / s² en Q11 dans [deltas].
  static int _gaussianProbability(
    int input,
    int mean,
    int std,
    Int16List deltas,
    int index,
  ) {
    var tmp32 = 131072 + (std >> 1);
    final invStd = _s16(_divW32W16(tmp32, std));
    var tmp16 = invStd >> 2;
    final invStd2 = _s16((tmp16 * tmp16) >> 2);
    tmp16 = _s16(input << 3);
    tmp16 = _s16(tmp16 - mean);
    final delta = _s16((invStd2 * tmp16) >> 10);
    deltas[index] = delta;
    tmp32 = (delta * tmp16) >> 9;
    var expValue = 0;
    if (tmp32 < _compVar) {
      tmp16 = _s16((_log2Exp * tmp32) >> 12);
      tmp16 = _s16(-tmp16);
      expValue = 0x0400 | (tmp16 & 0x03FF);
      tmp16 = _s16(tmp16 ^ 0xFFFF);
      tmp16 >>= 10;
      tmp16 += 1;
      expValue >>= tmp16;
    }
    return invStd * expValue;
  }

  static int _weightedAverage(
    Int16List data,
    int channel,
    int offset,
    List<int> weights,
  ) {
    var average = 0;
    for (var k = 0; k < 2; k++) {
      final index = channel + k * _channels;
      data[index] = data[index] + offset;
      average += data[index] * weights[index];
    }
    return average;
  }

  int _findMinimum(int featureValue, int channel) {
    final offset = channel << 4;
    final ages = _ages;
    final values = _lowValues;
    for (var i = 0; i < 16; i++) {
      if (ages[offset + i] != 100) {
        ages[offset + i]++;
      } else {
        for (var j = i; j < 15; j++) {
          values[offset + j] = values[offset + j + 1];
          ages[offset + j] = ages[offset + j + 1];
        }
        ages[offset + 15] = 101;
        values[offset + 15] = 10000;
      }
    }

    var position = -1;
    for (var i = 0; i < 16; i++) {
      if (featureValue < values[offset + i]) {
        position = i;
        break;
      }
    }
    if (position > -1) {
      for (var i = 15; i > position; i--) {
        values[offset + i] = values[offset + i - 1];
        ages[offset + i] = ages[offset + i - 1];
      }
      values[offset + position] = featureValue;
      ages[offset + position] = 1;
    }

    var median = 1600;
    if (_frameCounter > 2) {
      median = values[offset + 2];
    } else if (_frameCounter > 0) {
      median = values[offset];
    }
    var alpha = 0;
    if (_frameCounter > 0) {
      alpha = median < _meanValue[channel] ? _smoothingDown : _smoothingUp;
    }
    var tmp32 = (alpha + 1) * _meanValue[channel];
    tmp32 += (32767 - alpha) * median;
    tmp32 += 16384;
    _meanValue[channel] = _s32(tmp32) >> 15;
    return _meanValue[channel];
  }

  int _gmmProbability(int totalPower) {
    final (overhead1, overhead2, individualTest, totalTest) = _mode;
    final features = _features;
    var vadflag = 0;

    if (totalPower > _minEnergy) {
      final deltaN = _deltaN;
      final deltaS = _deltaS;
      final ngprvec = _ngprvec..fillRange(0, 12, 0);
      final sgprvec = _sgprvec..fillRange(0, 12, 0);
      var sumLogLikelihoodRatios = 0;
      var noise0 = 0;
      var speech0 = 0;

      for (var channel = 0; channel < _channels; channel++) {
        var h0Test = 0;
        var h1Test = 0;
        for (var k = 0; k < 2; k++) {
          final gaussian = channel + k * _channels;
          final noise = _s32(
            _noiseDataWeights[gaussian] *
                _gaussianProbability(
                  features[channel],
                  _noiseMeans[gaussian],
                  _noiseStds[gaussian],
                  deltaN,
                  gaussian,
                ),
          );
          h0Test = _s32(h0Test + noise);
          final speech = _s32(
            _speechDataWeights[gaussian] *
                _gaussianProbability(
                  features[channel],
                  _speechMeans[gaussian],
                  _speechStds[gaussian],
                  deltaS,
                  gaussian,
                ),
          );
          h1Test = _s32(h1Test + speech);
          if (k == 0) {
            noise0 = noise;
            speech0 = speech;
          }
        }

        final shiftsH0 = h0Test == 0 ? 31 : _normW32(h0Test);
        final shiftsH1 = h1Test == 0 ? 31 : _normW32(h1Test);
        final logLikelihoodRatio = _s16(shiftsH0 - shiftsH1);
        sumLogLikelihoodRatios += logLikelihoodRatio * _spectrumWeight[channel];
        if (logLikelihoodRatio * 4 > individualTest) vadflag = 1;

        final h0 = _s16(h0Test >> 12);
        if (h0 > 0) {
          final tmp32 = _s32((noise0 & 0xFFFFF000) << 2);
          ngprvec[channel] = _divW32W16(tmp32, h0);
          ngprvec[channel + _channels] = 16384 - ngprvec[channel];
        } else {
          ngprvec[channel] = 16384;
        }
        final h1 = _s16(h1Test >> 12);
        if (h1 > 0) {
          final tmp32 = _s32((speech0 & 0xFFFFF000) << 2);
          sgprvec[channel] = _divW32W16(tmp32, h1);
          sgprvec[channel + _channels] = 16384 - sgprvec[channel];
        }
      }

      if (sumLogLikelihoodRatios >= totalTest) vadflag |= 1;

      var maxspe = 12800;
      for (var channel = 0; channel < _channels; channel++) {
        final featureMinimum = _findMinimum(features[channel], channel);
        var noiseGlobalMean = _weightedAverage(
          _noiseMeans,
          channel,
          0,
          _noiseDataWeights,
        );
        final globalQ8 = _s16(noiseGlobalMean >> 6);

        for (var k = 0; k < 2; k++) {
          final gaussian = channel + k * _channels;
          final nmk = _noiseMeans[gaussian];
          final smk = _speechMeans[gaussian];
          var nsk = _noiseStds[gaussian];
          var ssk = _speechStds[gaussian];

          var nmk2 = nmk;
          if (vadflag == 0) {
            final delt = _s16((ngprvec[gaussian] * deltaN[gaussian]) >> 11);
            nmk2 = _s16(nmk + _s16((delt * _noiseUpdateConst) >> 22));
          }
          final ndelt = _s16((featureMinimum << 4) - globalQ8);
          var nmk3 = _s16(nmk2 + _s16((ndelt * _backEta) >> 9));
          final floor = _s16((k + 5) << 7);
          if (nmk3 < floor) nmk3 = floor;
          final ceiling = _s16((72 + k - channel) << 7);
          if (nmk3 > ceiling) nmk3 = ceiling;
          _noiseMeans[gaussian] = nmk3;

          if (vadflag != 0) {
            final delt = _s16((sgprvec[gaussian] * deltaS[gaussian]) >> 11);
            var tmp16 = _s16((delt * _speechUpdateConst) >> 21);
            var smk2 = _s16(smk + ((tmp16 + 1) >> 1));
            final maxmu = maxspe + 640;
            if (smk2 < _minimumMean[k]) smk2 = _minimumMean[k];
            if (smk2 > maxmu) smk2 = _s16(maxmu);
            _speechMeans[gaussian] = smk2;

            tmp16 = _s16((smk + 4) >> 3);
            tmp16 = _s16(features[channel] - tmp16);
            var tmp1 = (deltaS[gaussian] * tmp16) >> 3;
            var tmp2 = tmp1 - 4096;
            tmp16 = sgprvec[gaussian] >> 2;
            tmp1 = _s32(tmp16 * tmp2);
            tmp2 = tmp1 >> 4;
            final den = _s16(ssk * 10);
            if (tmp2 > 0) {
              tmp16 = _s16(_divW32W16(tmp2, den));
            } else {
              tmp16 = _s16(-_s16(_divW32W16(-tmp2, den)));
            }
            tmp16 = _s16(tmp16 + 128);
            ssk = _s16(ssk + (tmp16 >> 8));
            if (ssk < _minStd) ssk = _minStd;
            _speechStds[gaussian] = ssk;
          } else {
            var tmp16 = _s16(features[channel] - (nmk >> 3));
            var tmp1 = (deltaN[gaussian] * tmp16) >> 3;
            tmp1 -= 4096;
            tmp16 = _s16((ngprvec[gaussian] + 2) >> 2);
            final tmp2 = _s32(tmp16 * tmp1);
            tmp1 = tmp2 >> 14;
            if (tmp1 > 0) {
              tmp16 = _s16(_divW32W16(tmp1, nsk));
            } else {
              tmp16 = _s16(-_s16(_divW32W16(-tmp1, nsk)));
            }
            tmp16 = _s16(tmp16 + 32);
            nsk = _s16(nsk + (tmp16 >> 6));
            if (nsk < _minStd) nsk = _minStd;
            _noiseStds[gaussian] = nsk;
          }
        }

        noiseGlobalMean = _weightedAverage(
          _noiseMeans,
          channel,
          0,
          _noiseDataWeights,
        );
        var speechGlobalMean = _weightedAverage(
          _speechMeans,
          channel,
          0,
          _speechDataWeights,
        );
        final diff = _s16(
          _s16(speechGlobalMean >> 9) - _s16(noiseGlobalMean >> 9),
        );
        if (diff < _minimumDifference[channel]) {
          final gap = _s16(_minimumDifference[channel] - diff);
          final speechShift = _s16((13 * gap) >> 2);
          final noiseShift = _s16((3 * gap) >> 2);
          speechGlobalMean = _weightedAverage(
            _speechMeans,
            channel,
            speechShift,
            _speechDataWeights,
          );
          noiseGlobalMean = _weightedAverage(
            _noiseMeans,
            channel,
            -noiseShift,
            _noiseDataWeights,
          );
        }

        maxspe = _maximumSpeech[channel];
        var excess = _s16(speechGlobalMean >> 7);
        if (excess > maxspe) {
          excess -= maxspe;
          for (var k = 0; k < 2; k++) {
            final index = channel + k * _channels;
            _speechMeans[index] = _speechMeans[index] - excess;
          }
        }
        excess = _s16(noiseGlobalMean >> 7);
        if (excess > _maximumNoise[channel]) {
          excess -= _maximumNoise[channel];
          for (var k = 0; k < 2; k++) {
            final index = channel + k * _channels;
            _noiseMeans[index] = _noiseMeans[index] - excess;
          }
        }
      }
      _frameCounter++;
    }

    // Hystérésis : la voix se prolonge un peu après la dernière trame parlée.
    if (vadflag == 0) {
      if (_overHang > 0) {
        vadflag = 2 + _overHang;
        _overHang--;
      }
      _numOfSpeech = 0;
    } else {
      _numOfSpeech++;
      if (_numOfSpeech > _maxSpeechFrames) {
        _numOfSpeech = _maxSpeechFrames;
        _overHang = overhead2;
      } else {
        _overHang = overhead1;
      }
    }
    return vadflag;
  }
}
