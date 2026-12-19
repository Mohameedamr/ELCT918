"""
Download the project's ImageNet validation subset and write labels.txt.

The brief fixes the subset: ILSVRC2012_val_00000001.JPEG .. _00000100.JPEG
with their official labels, in torchvision's class order (0..999 = sorted
synset ids). This script fetches exactly those files and nothing else.

Two sources, pick one:

  --source hf      Hugging Face "ILSVRC/imagenet-1k" (gated: accept the terms
                   on the dataset page, then run  huggingface-cli login).
                   pip install datasets huggingface_hub
  --source kaggle  Kaggle "imagenet-object-localization-challenge" (join the
                   competition on the website, put kaggle.json in
                   C:\\Users\\<you>\\.kaggle\\).   pip install kaggle

Output (default):  ..\\imagenet_val100\\ILSVRC2012_val_000000NN.JPEG
                   ..\\imagenet_val100\\labels.txt

Run:   python get_imagenet_val100.py --source hf
"""
import argparse
import csv
import io
import os
import re
import sys
import zipfile

VAL_RE = re.compile(r"ILSVRC2012_val_(\d{8})")


def fname(i):
    return f"ILSVRC2012_val_{i:08d}.JPEG"


def write_labels(out, labels):
    with open(os.path.join(out, "labels.txt"), "w") as f:
        for i in sorted(labels):
            f.write(f"{fname(i)} {labels[i]}\n")
    print(f"labels.txt written: {len(labels)} lines")


# ----------------------------------------------------------------------------
def from_hf(out, n, max_scan):
    from datasets import load_dataset, Image
    ds = load_dataset("ILSVRC/imagenet-1k", split="validation", streaming=True)
    ds = ds.cast_column("image", Image(decode=False))     # keep bytes + path
    want = set(range(1, n + 1))
    labels = {}
    for k, ex in enumerate(ds):
        path = (ex["image"] or {}).get("path") or ""
        m = VAL_RE.search(path)
        if m is None:
            if k == 0:
                sys.exit("This copy of the dataset does not keep the original file\n"
                         "names, so the official images 1..100 cannot be identified.\n"
                         "Use  --source kaggle  instead.")
            continue
        idx = int(m.group(1))
        if idx in want:
            with open(os.path.join(out, fname(idx)), "wb") as f:
                f.write(ex["image"]["bytes"])
            labels[idx] = int(ex["label"])
            want.discard(idx)
            print(f"  got {fname(idx)}  label {labels[idx]:3d}   ({n - len(want)}/{n})")
            if not want:
                break
        if k and k % 2000 == 0:
            print(f"  scanned {k} images, still need {len(want)}")
        if k >= max_scan:
            sys.exit(f"Stopped after {max_scan} images, still missing {sorted(want)[:10]}...")
    return labels


# ----------------------------------------------------------------------------
def from_kaggle(out, n):
    from kaggle.api.kaggle_api_extended import KaggleApi
    comp = "imagenet-object-localization-challenge"
    api = KaggleApi()
    api.authenticate()

    def get(remote, dest_dir):
        api.competition_download_file(comp, remote, path=dest_dir, quiet=True)
        local = os.path.join(dest_dir, os.path.basename(remote))
        if not os.path.exists(local) and os.path.exists(local + ".zip"):
            with zipfile.ZipFile(local + ".zip") as z:
                z.extractall(dest_dir)
            os.remove(local + ".zip")
        return local

    meta = os.path.join(out, "_meta")
    os.makedirs(meta, exist_ok=True)
    synsets = [line.split()[0] for line in open(get("LOC_synset_mapping.txt", meta))]
    cls = {s: i for i, s in enumerate(sorted(synsets))}       # torchvision order
    sol = {}
    with open(get("LOC_val_solution.csv", meta)) as f:
        for row in csv.DictReader(f):
            sol[row["ImageId"]] = row["PredictionString"].split()[0]
    labels = {}
    for i in range(1, n + 1):
        stem = fname(i)[:-5]
        get(f"ILSVRC/Data/CLS-LOC/val/{fname(i)}", out)
        labels[i] = cls[sol[stem]]
        print(f"  got {fname(i)}  {sol[stem]}  label {labels[i]:3d}")
    return labels


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", choices=["hf", "kaggle"], default="hf")
    ap.add_argument("--n", type=int, default=100)
    ap.add_argument("--out", default=os.path.join("..", "imagenet_val100"))
    ap.add_argument("--max-scan", type=int, default=50000)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    labels = from_hf(a.out, a.n, a.max_scan) if a.source == "hf" else from_kaggle(a.out, a.n)
    write_labels(a.out, labels)
    # sanity: the first official validation image is a snake, class 65
    if 1 in labels and labels[1] != 65:
        print(f"WARNING: image 1 has label {labels[1]}, expected 65 (sea snake). "
              "Label order is probably wrong.")
    print(f"\nDone. Images and labels.txt are in {os.path.abspath(a.out)}")


if __name__ == "__main__":
    main()
