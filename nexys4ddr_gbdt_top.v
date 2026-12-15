`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 24.08.2026 23:00:04
// Design Name: 
// Module Name: nexys4ddr_gbdt_top
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module nexys4ddr_gbdt_top (
    input  wire        CLK100MHZ,   
    input  wire        CPU_RESETN,  // Active Low CPU Reset Button (C12)
    input  wire        uart_rxd,    // USB-UART RX (C4)
    output wire [7:0]  AN,          // 7-segment digit anodes
    output wire [6:0]  SEG,         // 7-segment cathode segments
    output wire        LED15,       // Lights up when inference finishes
    output wire        LED14        // Lights up if predicted_class == 1
);

    // ------------------------------------------------------------
    // UART Instantiation
    // ------------------------------------------------------------
    wire       rx_valid;
    wire [7:0] rx_byte;

    uart_rx #(.CLKS_PER_BIT(868)) u_uart_rx (
        .clk      (CLK100MHZ),
        .rst_n    (CPU_RESETN),
        .rx       (uart_rxd),
        .rx_valid (rx_valid),
        .rx_byte  (rx_byte)
    );

    // ------------------------------------------------------------
    // Latch 8 x 16-bit Q8.8 Features over UART
    // ------------------------------------------------------------
    reg signed [15:0] feature_array [0:7];
    reg [3:0]         byte_cnt;
    reg               start_pulse;
    reg [7:0]         high_byte;
    reg               has_result;

    always @(posedge CLK100MHZ or negedge CPU_RESETN) begin
        if (!CPU_RESETN) begin
            byte_cnt    <= 4'd0;
            start_pulse <= 1'b0;
            has_result  <= 1'b0;
        end else begin
            start_pulse <= 1'b0; // Default 1-cycle pulse

            if (rx_valid) begin
                if (byte_cnt[0] == 1'b0) begin
                    // Read High Byte (MSB)
                    high_byte <= rx_byte;
                    byte_cnt  <= byte_cnt + 1'b1;
                end else begin
                    // Read Low Byte (LSB) and combine into Q8.8 word
                    feature_array[byte_cnt[3:1]] <= {high_byte, rx_byte};
                    
                    if (byte_cnt == 4'd15) begin
                        byte_cnt    <= 4'd0;
                        start_pulse <= 1'b1; // Trigger inference FSM
                    end else begin
                        byte_cnt    <= byte_cnt + 1'b1;
                    end
                end
            end

            if (start_pulse) begin
                has_result <= 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // GBDT Inference Instance
    // ------------------------------------------------------------
    wire        done_sig;
    wire        predicted_class_sig;
    wire [31:0] score_out_sig;

  // Pack feature_array into 128-bit vector for GBDT core
    // ------------------------------------------------------------
    // 3. GBDT Inference Engine Instance
    // ------------------------------------------------------------
    wire        done_sig;
    wire        predicted_class_sig;
    wire [31:0] score_out_sig;

    gbdt_inference u_gbdt (
        .clk             (CLK100MHZ),
        .rst_n           (CPU_RESETN),
        .start           (start_pulse),
        .feature_reg     (feature_array),      // <--- Change .feature_flat back to .feature_reg
        .done            (done_sig),
        .predicted_class (predicted_class_sig),
        .score_out       (score_out_sig)
    );
    // ------------------------------------------------------------
    // 7-Segment P / NP Driver Instance
    // ------------------------------------------------------------
    seven_seg_pnp u_7seg (
        .clk             (CLK100MHZ),
        .rst_n           (CPU_RESETN),
        .has_result      (has_result),
        .predicted_class (predicted_class_sig),
        .AN              (AN),
        .SEG             (SEG)
    );

    assign LED15 = done_sig;
    assign LED14 = predicted_class_sig;

endmodule
