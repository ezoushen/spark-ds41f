#!/usr/bin/env bash
# Generate the six synthetic files on macOS. Run in an empty scratch directory.
set -euo pipefail
python3 - <<'PY'
from PIL import Image
from reportlab.pdfgen.canvas import Canvas
from reportlab.lib.utils import ImageReader

for name in ("sample", "picture"):
    pdf = Canvas(name + ".pdf")
    pdf.drawString(70, 760, "The city is Lisbon.")
    if name == "picture":
        pdf.drawImage(ImageReader(Image.new("RGB", (256, 256), "blue")), 70, 400)
    pdf.save()
PY
say -v Samantha -o voice.aiff 'The secret word is pineapple. The secret word is pineapple.'
ffmpeg -nostdin -v error -i voice.aiff -ar 16000 -ac 1 sample.wav
for color in blue red green; do
  ffmpeg -nostdin -v error -f lavfi -i "color=c=$color:s=256x256:r=6:d=4" \
    -i sample.wav -c:v libx264 -threads 1 -c:a aac "${color/blue/sample}.mp4"
done
