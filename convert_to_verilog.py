# ============================================================
# Convert gardner_pnp_model.json -> flattened fixed-point node ROM
# + Verilog inference module + testbench vectors
# ============================================================
#
# Node ROM layout (2 x 32-bit words per node, matches $readmemh):
#   Word A (control):  bit[31]     = is_leaf
#                       bit[18:16] = feature_idx (0-7, meaningless if leaf)
#                       bit[15:0]  = value (signed) --
#                                    threshold in Q8.8 if internal node,
#                                    leaf contribution in Q4.12 if leaf
#   Word B (children):  bit[31:16] = left_child_addr  (index into this ROM)
#                        bit[15:0]  = right_child_addr (index into this ROM)
#                        (both fields unused/zero for leaf nodes)
#
# Left = "yes" branch (feature < threshold), right = "no" branch --
# matches XGBoost's own convention exactly (verified against the
# golden-model check earlier: float32 comparison, feature < threshold
# -> yes/left).
#
# Tree root addresses are emitted separately (25 entries) so the FSM
# knows where each tree starts in the shared ROM.

import json
import xgboost
import numpy as np

MODEL_PATH = 'gardner_pnp_model.json'
Q_FEAT_FRAC = 8    # Q8.8 for features / thresholds
Q_LEAF_FRAC = 12   # Q4.12 for leaf values / accumulator

TOP8_FEATS = ['glucose', 'm_proc_IM', 'n_frozen', 'P', 'm_proc_density', 'age',
              'm_proc_method', 'm_proc_NP']

def to_fixed(val, frac_bits):
    return int(np.round(val * (1 << frac_bits)))

def to_hex16(val):
    """Two's complement 16-bit hex, for embedding in a 32-bit ROM word."""
    if val < 0:
        val = (1 << 16) + val
    return val & 0xFFFF

# ------------------------------------------------------------
# 1. Load model, flatten every tree into the shared node array
# ------------------------------------------------------------
booster = xgboost.Booster()
booster.load_model(MODEL_PATH)
cfg = json.loads(booster.save_config())
raw_bs = cfg['learner']['learner_model_param']['base_score']
# XGBoost sometimes stores this as a string like "[5E-1]" rather than a list/float
if isinstance(raw_bs, str):
    base_score = float(raw_bs.strip('[]'))
elif isinstance(raw_bs, list):
    base_score = float(raw_bs[0])
else:
    base_score = float(raw_bs)
assert abs(base_score - 0.5) < 1e-6, (
    f"base_score={base_score}, expected 0.5 -- the '> 0' decision boundary "
    f"assumption below would be wrong; tell me and I'll add the offset term.")

trees_raw = [json.loads(t) for t in booster.get_dump(dump_format='json')]

nodes = []          # flat list of dicts: {is_leaf, feature_idx, value_fixed, left, right}
tree_roots = []      # index into `nodes` where each tree starts

def flatten(node):
    """Recursively flatten one tree into the shared `nodes` list, return this node's index."""
    if 'leaf' in node:
        idx = len(nodes)
        nodes.append({'is_leaf': True, 'feature_idx': 0,
                       'value_fixed': to_fixed(node['leaf'], Q_LEAF_FRAC),
                       'left': 0, 'right': 0})
        return idx
    # reserve this node's slot first so children get higher indices (order doesn't
    # strictly matter for correctness, just needs children resolved before we
    # write this node's left/right fields)
    idx = len(nodes)
    nodes.append(None)  # placeholder
    fname = node['split']
    feature_idx = int(fname[1:])  # 'f3' -> 3
    threshold_fixed = to_fixed(node['split_condition'], Q_FEAT_FRAC)
    left_idx = flatten(node['children'][0])   # yes/left branch
    right_idx = flatten(node['children'][1])  # no/right branch
    nodes[idx] = {'is_leaf': False, 'feature_idx': feature_idx,
                  'value_fixed': threshold_fixed, 'left': left_idx, 'right': right_idx}
    return idx

for t in trees_raw:
    tree_roots.append(flatten(t))

print(f"Flattened {len(trees_raw)} trees into {len(nodes)} total nodes")
print(f"Tree root addresses: {tree_roots}")

# ------------------------------------------------------------
# 2. Write the ROM .mem file (2 words per node, $readmemh format)
# ------------------------------------------------------------
with open('gbdt_rom.mem', 'w') as f:
    for n in nodes:
        is_leaf_bit = 1 if n['is_leaf'] else 0
        ctrl_word = (is_leaf_bit << 31) | ((n['feature_idx'] & 0x7) << 16) | to_hex16(n['value_fixed'])
        children_word = ((n['left'] & 0xFFFF) << 16) | (n['right'] & 0xFFFF)
        f.write(f"{ctrl_word:08X}\n")
        f.write(f"{children_word:08X}\n")
print(f"Wrote gbdt_rom.mem ({len(nodes)*2} words, {len(nodes)} nodes)")

# ------------------------------------------------------------
# 3. Write tree root addresses as a Verilog header (localparam array)
# ------------------------------------------------------------
with open('tree_roots.vh', 'w') as f:
    f.write("// Auto-generated: root node address of each of the 25 trees\n")
    f.write(f"localparam NUM_TREES = {len(tree_roots)};\n")
    f.write(f"localparam NUM_NODES = {len(nodes)};\n")
    f.write(f"localparam ROM_ADDR_WIDTH = {max(1, (len(nodes)*2 - 1).bit_length())};\n")
    f.write("reg [15:0] tree_root [0:NUM_TREES-1];\n")
    f.write("initial begin\n")
    for i, r in enumerate(tree_roots):
        f.write(f"  tree_root[{i}] = 16'd{r};\n")
    f.write("end\n")
print("Wrote tree_roots.vh")

# ------------------------------------------------------------
# 4. Testbench vectors: a handful of real samples with known
#    fixed-point-simulated expected outputs, for Vivado simulation
#    BEFORE bringing this up on real hardware.
# ------------------------------------------------------------
feat_idx_map = {f'f{i}': i for i in range(8)}

def eval_tree_fixed(node, x_fixed):
    if 'leaf' in node:
        return node['leaf']
    fname = node['split']
    fval_fixed = to_fixed(x_fixed[feat_idx_map[fname]], 0)  # x_fixed already raw values here
    thresh_fixed = to_fixed(node['split_condition'], Q_FEAT_FRAC)
    fval_q = to_fixed(x_fixed[feat_idx_map[fname]], Q_FEAT_FRAC)
    child = node['children'][0] if fval_q < thresh_fixed else node['children'][1]
    return eval_tree_fixed(child, x_fixed)

# a few representative synthetic vectors spanning the known feature ranges,
# since we don't have the raw held-out data here -- replace these with real
# patient rows from your own validation split for a true test
sample_vectors = [
    {'glucose': 4.2, 'm_proc_IM': 9.0, 'n_frozen': 2, 'P': 0.61, 'm_proc_density': 37.55,
     'age': 31, 'm_proc_method': 1, 'm_proc_NP': 9.44},
    {'glucose': 5.8, 'm_proc_IM': 9.7, 'n_frozen': 4, 'P': 5.61, 'm_proc_density': 55.0,
     'age': 27, 'm_proc_method': 0, 'm_proc_NP': 9.0},
]

with open('testbench_vectors.txt', 'w') as f:
    f.write("# feature values (raw units) -> quantized Q8.8 inputs -> expected fixed-point sum -> predicted class\n")
    for v in sample_vectors:
        x = [v[feat] for feat in TOP8_FEATS]
        score_fixed = sum(eval_tree_fixed(t, x) for t in trees_raw)
        pred = 1 if score_fixed > 0 else 0
        feat_fixed = [to_fixed(val, Q_FEAT_FRAC) for val in x]
        f.write(f"features_raw={x}\n")
        f.write(f"features_q8_8_hex={[f'{to_hex16(fv):04X}' for fv in feat_fixed]}\n")
        f.write(f"expected_score(real units)={score_fixed:.5f}\n")
        f.write(f"expected_prediction={pred}\n\n")
print("Wrote testbench_vectors.txt")
