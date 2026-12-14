#!/usr/bin/env python3
"""Reproducible conversion of the NIMA MobileNet models (idealo/image-quality-assessment, Apache-2.0)
to Core ML, with parity references.

Steps (each checked, the run stops on any mismatch):
1. download the pinned weights from the official repository and verify their SHA-256;
2. rebuild the Keras model exactly as the repository does (MobileNet, include_top=False, average pooling,
   dropout, Dense(10, softmax)) and load the weights;
3. add the mean score (sum of i * p_i, 1...10) as a second output;
4. convert to a Core ML ML Program (iOS 17) with the image preprocessing baked in
   (MobileNet: x / 127.5 - 1, RGB, 224 x 224), float16 weights and compute (about 6.6 MB each; int8
   weight quantisation was tried and rejected: some all-zero weight tensors quantise to invalid values);
5. generate the synthetic parity images (no photos: nothing copyrighted) and write the Keras reference
   outputs; the Core ML outputs are compared to them in the iOS test `AssessmentModelTests` (Core ML
   cannot run on Linux), which reports the rank correlation and the largest difference;
6. print the model sizes.

Usage: python convert_nima.py --out CameraTransfer/Resources/Models --parity CameraTransferTests/ModelParity
Requires: tensorflow-cpu==2.15.1, coremltools==8.3.0, numpy<2, pillow (see requirements.txt).
"""
import argparse
import hashlib
import json
import os
import shutil
import sys
import urllib.request

import numpy as np
from PIL import Image

COMMIT = "dceaf7c2d218bc6e80b21d6e147e3b56a21b7f31"
BASE = f"https://github.com/idealo/image-quality-assessment/raw/{COMMIT}/models/MobileNet/"
MODELS = {
    "NIMAAesthetic": {
        "file": "weights_mobilenet_aesthetic_0.07.hdf5",
        "sha256": "e563ad91b3d47410e45f7238f07ab8f6abd1bd0c4b18a4b0af9c681a21a91cb2",
        "description": "NIMA aesthetic score (MobileNet, trained on AVA) by idealo, Apache-2.0. "
                       "Mean of a 1-10 rating distribution; higher = more appealing to AVA raters.",
    },
    "NIMATechnical": {
        "file": "weights_mobilenet_technical_0.11.hdf5",
        "sha256": "78c8bb95098fd27695de4147465f4fd504d0ca5e11699a487534854b5aeb3036",
        "description": "NIMA technical quality score (MobileNet, trained on TID2013) by idealo, Apache-2.0. "
                       "Mean of a 1-10 rating distribution; higher = fewer visible distortions.",
    },
}
SIZE = 224


def download(name, cache):
    spec = MODELS[name]
    path = os.path.join(cache, spec["file"])
    if not os.path.exists(path):
        print(f"Downloading {BASE + spec['file']}")
        urllib.request.urlretrieve(BASE + spec["file"], path)
    digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
    if digest != spec["sha256"]:
        sys.exit(f"SHA-256 mismatch for {spec['file']}: {digest}")
    print(f"{spec['file']}: SHA-256 OK")
    return path


def build(weights):
    import tensorflow as tf
    image = tf.keras.Input(shape=(SIZE, SIZE, 3), name="image")
    base = tf.keras.applications.MobileNet(input_tensor=image, weights=None, include_top=False, pooling="avg")
    x = tf.keras.layers.Dropout(0)(base.output)
    distribution = tf.keras.layers.Dense(10, activation="softmax", name="distribution")(x)
    model = tf.keras.Model(base.inputs, distribution)
    model.load_weights(weights)
    ratings = tf.constant(np.arange(1, 11, dtype=np.float32).reshape(10, 1))
    score = tf.keras.layers.Lambda(lambda p: tf.matmul(p, ratings), name="score")(distribution)
    return tf.keras.Model(model.inputs, [distribution, score])


# ---- Synthetic parity images (deterministic; 224 x 224 so no resizing differs between frameworks) ----

def _rng(seed):
    return np.random.default_rng(seed)


def _discs(seed=1):
    rng = _rng(seed)
    img = np.full((SIZE, SIZE, 3), 0.45)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    for _ in range(90):
        cx, cy, r = rng.uniform(0, SIZE), rng.uniform(0, SIZE), rng.uniform(3, 26)
        colour = rng.uniform(0.05, 0.95, 3)
        mask = (xx - cx) ** 2 + (yy - cy) ** 2 < r * r
        img[mask] = colour
    return img


def _blur(img, radius):
    from PIL import ImageFilter
    pil = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))
    return np.asarray(pil.filter(ImageFilter.GaussianBlur(radius))).astype(np.float64) / 255


def _landscape(tilt_degrees, seed=3):
    rng = _rng(seed)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float64)
    a = np.radians(tilt_degrees)
    d = (yy - SIZE * 0.45) * np.cos(a) + (xx - SIZE / 2) * np.sin(a)
    sky = np.stack([0.45 + 0.3 * (1 - yy / SIZE), 0.6 + 0.25 * (1 - yy / SIZE), np.full_like(yy, 0.92)], -1)
    ground = np.stack([0.25 + 0.1 * rng.random((SIZE, SIZE)), 0.4 + 0.1 * rng.random((SIZE, SIZE)),
                       0.18 + 0.05 * rng.random((SIZE, SIZE))], -1)
    t = (1 / (1 + np.exp(-d / 1.0)))[..., None]
    return sky * (1 - t) + ground * t


def parity_images():
    sharp = _discs()
    images = {
        "sharp_texture": sharp,
        "blurred_texture": _blur(sharp, 4),
        "noisy_texture": np.clip(sharp + _rng(5).normal(0, 0.12, sharp.shape), 0, 1),
        "clipped_texture": np.clip(sharp * 2.6 + 0.35, 0, 1),
        "dark_texture": sharp * 0.12,
        "level_landscape": _landscape(0),
        "tilted_landscape": _landscape(12),
        "blurred_landscape": _blur(_landscape(0), 3),
        "flat_grey": np.full((SIZE, SIZE, 3), 0.5),
        "colour_gradient": np.stack(np.meshgrid(np.linspace(0, 1, SIZE), np.linspace(1, 0, SIZE)) + [np.full((SIZE, SIZE), 0.5)], -1),
    }
    return {name: (np.clip(img, 0, 1) * 255).round().astype(np.uint8) for name, img in images.items()}


def convert(model, name, out_dir):
    import coremltools as ct
    mlmodel = ct.convert(
        model,
        inputs=[ct.ImageType(name="image", shape=(1, SIZE, SIZE, 3), scale=1 / 127.5, bias=[-1.0, -1.0, -1.0],
                             color_layout=ct.colorlayout.RGB)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    spec = mlmodel.get_spec()
    outputs = [o.name for o in spec.description.output]
    renames = dict(zip(outputs, ["distribution", "score"]))
    for old, new in renames.items():
        if old != new:
            ct.utils.rename_feature(spec, old, new)
    mlmodel = ct.models.MLModel(spec, weights_dir=mlmodel.weights_dir)
    mlmodel.short_description = MODELS[name]["description"]
    mlmodel.author = "idealo internet GmbH (weights, Apache-2.0); converted for Photo Super App"
    mlmodel.license = "Apache-2.0 (weights and code: github.com/idealo/image-quality-assessment @ " + COMMIT[:7] + ")"
    mlmodel.version = "1.0"
    path = os.path.join(out_dir, name + ".mlpackage")
    if os.path.exists(path):
        shutil.rmtree(path)
    mlmodel.save(path)
    return path


def tree_size(path):
    return sum(os.path.getsize(os.path.join(d, f)) for d, _, files in os.walk(path) for f in files)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--parity", required=True)
    parser.add_argument("--cache", default="/tmp/nima-weights")
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    os.makedirs(args.parity, exist_ok=True)
    os.makedirs(args.cache, exist_ok=True)

    images = parity_images()
    for image_name, pixels in images.items():
        Image.fromarray(pixels).save(os.path.join(args.parity, image_name + ".png"))
    batch = np.stack([images[k] for k in sorted(images)]).astype(np.float32) / 127.5 - 1

    reference = {"source": f"idealo/image-quality-assessment@{COMMIT}", "images": sorted(images), "models": {}}
    for name in MODELS:
        model = build(download(name, args.cache))
        distribution, score = model.predict(batch, verbose=0)
        reference["models"][name] = {
            "score": [round(float(s[0]), 5) for s in score],
            "distribution": [[round(float(v), 5) for v in row] for row in distribution],
        }
        for image_name, s in zip(sorted(images), score):
            print(f"{name} {image_name}: {s[0]:.3f}")
        path = convert(model, name, args.out)
        print(f"{name}: {tree_size(path) / 1e6:.2f} MB at {path}")
    with open(os.path.join(args.parity, "reference.json"), "w") as f:
        json.dump(reference, f, indent=1)
    total = sum(tree_size(os.path.join(args.out, n + ".mlpackage")) for n in MODELS)
    print(f"Total model size: {total / 1e6:.2f} MB")


if __name__ == "__main__":
    main()
