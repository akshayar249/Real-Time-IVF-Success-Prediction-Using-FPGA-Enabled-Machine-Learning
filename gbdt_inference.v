// ============================================================
// gbdt_inference.v -- sequential tree-traversal inference engine
// for the 25-tree, 8-feature, depth-4 XGBoost model.
//
// ROM layout (see convert_to_verilog.py): 2 words per node, node
// index N lives at ROM word addresses [2*N] (control) and [2*N+1]
// (children). Loaded from gbdt_rom.mem via $readmemh.
//
// Fixed-point formats (validated bit-exact against float32 model,
// 0 prediction flips across 2542 samples):
//   Features / thresholds: Q8.8  (16-bit signed)
//   Leaf values / accumulator: Q4.12 (accumulator widened to 32-bit
//                              signed for headroom, no overflow risk)
//
// INTERFACE ASSUMPTION: feature_reg[0..7] must already contain the
// 8 features as Q8.8 fixed-point (quantize on the host/PC side before
// sending over UART -- this keeps the FPGA side to integer comparisons
// only, no float-to-fixed conversion logic needed in hardware). Wire
// your existing UART RX to latch 8 x 16-bit words into feature_reg
// before pulsing `start`.
// ============================================================

module gbdt_inference (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         start,                  // pulse high for 1 cycle once all 8 features are loaded
    input  wire signed [15:0] feature_reg [0:7], // Q8.8 fixed-point, one per feature
    output reg          done,                   // pulses high for 1 cycle when result is valid
    output reg          predicted_class,        // 1 = positive (pregnant / label=1), 0 = negative
    output reg signed [31:0] score_out           // raw accumulated score, Q4.12 units -- for debug/UART TX
);

`include "tree_roots.vh"

    // ------------------------------------------------------------
    // Node ROM: 2 words per node (see header comment above)
    // ------------------------------------------------------------
    reg [31:0] rom [0:NUM_NODES*2-1];
    // NOTE: path is relative to the Vivado working directory. Add
    // ../data/gbdt_rom.mem as a "Memory Initialization File" in the
    // Vivado sources panel so both simulation and synthesis resolve it.
    initial $readmemh("gbdt_rom.mem", rom);

    // ------------------------------------------------------------
    // FSM state
    // ------------------------------------------------------------
    localparam S_IDLE        = 3'd0,
               S_READ_CTRL   = 3'd1,
               S_READ_CTRL2  = 3'd2,
               S_READ_CHILD  = 3'd3,
               S_READ_CHILD2 = 3'd4,
               S_DECIDE      = 3'd5,
               S_NEXT_TREE   = 3'd6,
               S_DONE        = 3'd7;

    reg [2:0] state;
    reg [$clog2(NUM_TREES+1)-1:0] tree_idx;
    reg [ROM_ADDR_WIDTH-1:0] node_addr;          // node index (not word address)
    reg [31:0] ctrl_word, children_word;
    reg signed [31:0] accumulator;

    wire is_leaf       = ctrl_word[31];
    wire [2:0] feat_idx = ctrl_word[18:16];
    wire signed [15:0] node_value = ctrl_word[15:0];   // threshold (internal) or leaf (leaf), sign bit preserved
    wire [15:0] left_child  = children_word[31:16];
    wire [15:0] right_child = children_word[15:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state           <= S_IDLE;
            done            <= 1'b0;
            predicted_class <= 1'b0;
            score_out       <= 32'sd0;
            accumulator     <= 32'sd0;
            tree_idx        <= 0;
            node_addr       <= 0;
        end else begin
            done <= 1'b0;  // default; pulsed high only in S_DONE

            case (state)
                S_IDLE: begin
                    if (start) begin
                        accumulator <= 32'sd0;
                        tree_idx    <= 0;
                        node_addr   <= tree_root[0][ROM_ADDR_WIDTH-1:0];
                        state       <= S_READ_CTRL;
                    end
                end

                // two-cycle ROM read for the control word (address, then capture)
                S_READ_CTRL: begin
                    state <= S_READ_CTRL2;
                end
                S_READ_CTRL2: begin
                    ctrl_word <= rom[node_addr * 2];
                    state     <= S_READ_CHILD;
                end

                // two-cycle ROM read for the children word
                S_READ_CHILD: begin
                    state <= S_READ_CHILD2;
                end
                S_READ_CHILD2: begin
                    children_word <= rom[node_addr * 2 + 1];
                    state         <= S_DECIDE;
                end

                S_DECIDE: begin
                    if (is_leaf) begin
                        // sign-extend the Q4.12 leaf value into the 32-bit accumulator
                        accumulator <= accumulator + {{16{node_value[15]}}, node_value};
                        state <= S_NEXT_TREE;
                    end else begin
                        // signed comparison: feature < threshold -> left (yes), else right (no)
                        if (feature_reg[feat_idx] < node_value)
                            node_addr <= left_child[ROM_ADDR_WIDTH-1:0];
                        else
                            node_addr <= right_child[ROM_ADDR_WIDTH-1:0];
                        state <= S_READ_CTRL;
                    end
                end

                S_NEXT_TREE: begin
                    if (tree_idx == NUM_TREES - 1) begin
                        state <= S_DONE;
                    end else begin
                        tree_idx  <= tree_idx + 1'b1;
                        node_addr <= tree_root[tree_idx + 1'b1][ROM_ADDR_WIDTH-1:0];
                        state     <= S_READ_CTRL;
                    end
                end

                S_DONE: begin
                    score_out       <= accumulator;
                    predicted_class <= ($signed(accumulator) > 0) ? 1'b1 : 1'b0;
                    done            <= 1'b1;
                    state           <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
