`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 24.08.2026 22:58:48
// Design Name: 
// Module Name: seven_seg_pnp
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

module seven_seg_pnp (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       has_result,       // 1 = display class result, 0 = idle dashes
    input  wire       predicted_class,  // 1 = P, 0 = NP
    output reg  [7:0] AN,               // Active LOW digit enables
    output reg  [6:0] SEG               // Active LOW segment signals (CA to CG)
);

    // Refresh clock divider (~1 kHz total sweep)
    reg [16:0] refresh_counter;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) refresh_counter <= 17'd0;
        else        refresh_counter <= refresh_counter + 1'b1;
    end

    wire [2:0] active_digit = refresh_counter[16:14];

    // Character pattern defines (Active LOW: 0 = LED ON, 1 = LED OFF)
    // Segments: [0]=A, [1]=B, [2]=C, [3]=D, [4]=E, [5]=F, [6]=G
    localparam CHAR_BLANK = 7'b1111111;
    localparam CHAR_DASH  = 7'b0111111; // G active
    localparam CHAR_P     = 7'b0001100; // A, B, E, F, G active
    localparam CHAR_N     = 7'b0101000; // A, B, C, E, F active (looks like N)

    always @(*) begin
        if (!has_result) begin
            // Display dashes on center digits when waiting for UART inputs
            case (active_digit)
                3'd3: begin AN = 8'b11110111; SEG = CHAR_DASH; end
                3'd4: begin AN = 8'b11101111; SEG = CHAR_DASH; end
                default: begin AN = 8'b11111111; SEG = CHAR_BLANK; end
            endcase
        end else if (predicted_class) begin
            // Display "P" on Digit 0 (rightmost digit)
            case (active_digit)
                3'd0: begin AN = 8'b11111110; SEG = CHAR_P; end
                default: begin AN = 8'b11111111; SEG = CHAR_BLANK; end
            endcase
        end else begin
            // Display "NP" on Digits 1 and 0
            case (active_digit)
                3'd1: begin AN = 8'b11111101; SEG = CHAR_N; end
                3'd0: begin AN = 8'b11111110; SEG = CHAR_P; end
                default: begin AN = 8'b11111111; SEG = CHAR_BLANK; end
            endcase
        end
    end

endmodule
