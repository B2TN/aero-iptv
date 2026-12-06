#!/usr/bin/env bash
# Compile le FFmpeg réduit livré avec la version Windows.
#
# Il ne sert qu'à lire le son déjà reçu, pour caler les sous-titres sur la
# voix : quelques formats (MKV, MP4, TS, AVI, FLV) et leurs décodeurs audio,
# rien d'autre. La version 6.0 est celle que le lecteur embarque sur Android :
# le même code Dart lit ainsi les mêmes structures des deux côtés.
#
# À lancer dans le terminal UCRT64 de MSYS2 (gcc, make, diffutils, pkgconf) :
#
#   tool/build_ffmpeg_windows.sh <ffmpeg-6.0.tar.xz> <dossier de travail>
#
# Les sources viennent de https://ffmpeg.org/releases/ffmpeg-6.0.tar.xz,
# signées par la clé « FFmpeg release signing key ». Elles ne sont pas
# modifiées. FFmpeg est publié sous licence LGPL 2.1 ou ultérieure ; cette
# configuration n'active aucune partie GPL.
set -euo pipefail

archive="${1:?archive ffmpeg-6.0.tar.xz}"
work="${2:?dossier de travail}"
here="$(cd "$(dirname "$0")/.." && pwd)"
target="$here/app/windows/ffmpeg"

mkdir -p "$work"
cd "$work"
rm -rf ffmpeg-6.0 install
tar -xf "$archive"
cd ffmpeg-6.0

decoders=aac,aac_latm,ac3,eac3,mp1,mp2,mp3,mp1float,mp2float,mp3float,opus
decoders+=,vorbis,flac,dca,truehd,mlp,alac,pcm_s16le,pcm_s16be,pcm_s24le
decoders+=,pcm_s24be,pcm_s32le,pcm_f32le,pcm_u8,pcm_bluray,pcm_dvd

# Les compilateurs récents refusent des écritures que FFmpeg 6.0 tolérait :
# l'assembleur en ligne et ces avertissements ne servent pas à l'audio.
./configure \
  --prefix="$work/install" \
  --enable-shared --disable-static \
  --disable-programs --disable-doc --disable-debug \
  --disable-everything --disable-autodetect --disable-network \
  --disable-avdevice --disable-avfilter --disable-swscale \
  --disable-postproc \
  --disable-pthreads --disable-w32threads \
  --disable-x86asm --disable-inline-asm \
  --enable-small \
  --enable-protocol=file \
  --enable-demuxer=matroska,mov,mpegts,avi,flv \
  --enable-parser=aac,aac_latm,ac3,mpegaudio,opus,vorbis,flac,dca,mlp \
  --enable-decoder="$decoders" \
  --extra-cflags="-std=gnu17 -Wno-error=incompatible-pointer-types -Wno-error=int-conversion" \
  --extra-ldflags="-static-libgcc -static"

make -j"$(nproc)"
make install

mkdir -p "$target"
cp "$work"/install/bin/avcodec-60.dll "$work"/install/bin/avformat-60.dll \
  "$work"/install/bin/avutil-58.dll "$work"/install/bin/swresample-4.dll \
  "$target/"
strip --strip-unneeded "$target"/*.dll
cp COPYING.LGPLv2.1 "$target/COPYING.LGPLv2.1.txt"
ls -l "$target"
