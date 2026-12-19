# Running Task 1 on Windows — exact steps

Your folder:
`C:\Users\alsaad\Documents\GitHub\ELCT918\project\elct918_task1\elct918\python`

Total time: about 1 hour, mostly downloads. Everything is typed into **Anaconda Prompt**.

---

## Step 0 — Free disk space (5 min)

Your C: drive is nearly full. Open File Explorer → This PC and check C:.
You need **at least 5 GB free** (torch ≈ 1 GB installed, plus pip's cache).
If it's less, empty the Recycle Bin and run Disk Cleanup (Start → type *Disk Cleanup*).

## Step 1 — Open Anaconda Prompt and check Python (1 min)

Start menu → type **Anaconda Prompt** → open it. Then:

```bat
python --version
```

Any 3.9–3.12 is fine. Then go to your folder:

```bat
cd /d "C:\Users\alsaad\Documents\GitHub\ELCT918\project\elct918_task1\elct918\python"
```

## Step 2 — Install the libraries (10 min)

```bat
pip install numpy pillow
pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu
pip install datasets huggingface_hub
```

The `--index-url …/cpu` line gets the CPU-only torch (about 200 MB instead of 2.5 GB).

## Step 3 — Quick self-test (2 min)

```bat
python test_fixedpoint.py
python test_pipeline.py
```

Expect `ALL TESTS PASSED` from the first. The second prints three tables. The
20-bit one should show conv1…conv5 SQNR = **42.1 / 34.6 / 31.1 / 27.0 / 24.7**.
Matching numbers show the PC computes identically to the reference run.

(`test_fastconv.py` and `test_hw_order.py` need the C kernel, which needs a C compiler
on Windows. Skip them; they pass on Linux with gcc. Without the C kernel everything runs
in NumPy, just slower.)

## Step 4 — Get access to ImageNet on Hugging Face (5 min, in the browser)

1. Make a free account at huggingface.co (or log in).
2. Open **huggingface.co/datasets/ILSVRC/imagenet-1k**, read the terms, click **Agree and access**.
3. Open **huggingface.co/settings/tokens** → **Create new token** → type *Read* → copy it.
4. Back in Anaconda Prompt:

```bat
huggingface-cli login
```

Paste the token (it stays invisible while you paste — that's normal), press Enter, answer `n` to the git question.

## Step 5 — Download the 100 images and write labels.txt (5–20 min)

```bat
python get_imagenet_val100.py --source hf
```

It prints `got ILSVRC2012_val_00000001.JPEG label 65 (1/100)` and so on, and stops at 100.
Result: `C:\...\elct918\imagenet_val100\` with 100 JPEGs and `labels.txt`.

**If it says the dataset "does not keep the original file names":** use Kaggle instead.
1. kaggle.com → sign in → open the competition *ImageNet Object Localization Challenge* → **Join** / accept rules.
2. kaggle.com → your picture → Settings → **Create New Token** → it downloads `kaggle.json`.
3. Move it to `C:\Users\alsaad\.kaggle\kaggle.json` (make the `.kaggle` folder if missing).
4. `pip install kaggle`  then  `python get_imagenet_val100.py --source kaggle`

## Step 6 — Run Task 1 (15–30 min without the C kernel)

```bat
python task1_prepare_model.py --images ..\imagenet_val100 --labels ..\imagenet_val100\labels.txt
```

What you'll see, in order:
1. `[1] float32 accuracy` — expect roughly **top-1 50–65 %, top-5 75–85 %** on 100 images (AlexNet is 56.5 % / 79.1 % on the full 50,000). If top-1 is below 30 % the script stops and says your labels are in the wrong order.
2. `[2] quantizing` — one line per layer with `shift`, `out_shift` and `PE-peak` (must be ≤ 32767), then the quantized accuracy.
3. `[3] dumping references` and `[4] exporting` — the hex files for the testbench.

Output folder: `C:\...\elct918\build\` — `task1_summary.json`, `layer_config.txt`, `hex\`, `ref\`.

## Step 7 — Check the output

Open `build\task1_summary.json` and compare the accuracy with section 1 of
`report\RESULTS_FOR_REPORT.md`.

---

## Optional — confirm the PE at p = 24 in Vivado (5 min)

In Icarus Verilog, with the unchanged Lab 5 RTL and testbench, **all 6 cases PASS**,
with cycle counts exactly `S + E·(S·p + p + 2)`. Running it in Vivado gives the
official confirmation for the report.

1. In Anaconda Prompt:
   ```bat
   cd /d "C:\Users\alsaad\Documents\GitHub\ELCT918\project\pe_p24_check\python"
   python make_p24_vectors.py
   ```
2. Start menu → **Vivado 2020.1** folder → open the Vivado command prompt (the one Lab 5's `run_sim.bat` used). Then:
   ```bat
   cd /d "C:\Users\alsaad\Documents\GitHub\ELCT918\project\pe_p24_check\sim"
   run_p24_check.bat
   ```
3. Expect `ALL CASES PASS` with cases at p = 24, S = 5, E = 27 and p = 24, S = 3, E = 13.
