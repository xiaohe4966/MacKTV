import math
import os
import struct
import sys
import wave

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "build", "test-tone.wav")
os.makedirs(os.path.dirname(path), exist_ok=True)

rate = 44100
seconds = 10
amplitude = 0.35

with wave.open(path, "wb") as wav:
    wav.setnchannels(2)
    wav.setsampwidth(2)
    wav.setframerate(rate)
    frames = bytearray()
    for i in range(rate * seconds):
        # 440 Hz 简单正弦，左右声道相位差 90 度，便于区分声道
        t = i / rate
        left = amplitude * math.sin(2 * math.pi * 440 * t)
        right = amplitude * math.sin(2 * math.pi * 440 * t + math.pi / 2)
        frames += struct.pack("<hh", int(left * 32767), int(right * 32767))
    wav.writeframes(bytes(frames))

print(path)
