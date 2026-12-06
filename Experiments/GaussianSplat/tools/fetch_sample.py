"""Downloads the open sample splat the renderer tests use into Experiments/GaussianSplat/data/.

    python Experiments/GaussianSplat/tools/fetch_sample.py

demo.sog is the sample of the GDGS add-on (ReconWorldLab, MIT), about 3.4 MB.
"""
import pathlib
import urllib.request

URL = "https://github.com/ReconWorldLab/godot-gaussian-splatting/raw/main/samples/assets/demo.sog"
OUT = pathlib.Path(__file__).resolve().parent.parent / "data" / "demo.sog"

if __name__ == "__main__":
    OUT.parent.mkdir(parents=True, exist_ok=True)
    urllib.request.urlretrieve(URL, OUT)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")
