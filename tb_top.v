`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 24.08.2026 23:17:17
// Design Name: 
// Module Name: tb_top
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


`timescale 1ns / 1ps

module tb_top;

    reg        clk;
    reg        rst_n;
    reg        uart_rxd;
    wire [7:0] AN;
    wire [6:0] SEG;
    wire       LED15;
    wire       LED14;

    // Instantiate Top-Level Design
    nexys4ddr_gbdt_top uut (
        .CLK100MHZ (clk),
        .CPU_RESETN(rst_n),
        .uart_rxd  (uart_rxd),
        .AN        (AN),
        .SEG       (SEG),
        .LED15     (LED15),
        .LED14     (LED14)
    );

    // 100 MHz Clock Generation (10ns period)
    always #5 clk = ~clk;

    // Task to transmit 1 byte over UART (115200 Baud = ~8680ns per bit)
    task send_uart_byte(input [7:0] data);
        integer i;
        begin
            uart_rxd = 1'b0; // Start Bit
            #8680;
            for (i = 0; i < 8; i = i + 1) begin
                uart_rxd = data[i]; // Data Bits (LSB first)
                #8680;
            end
            uart_rxd = 1'b1; // Stop Bit
            #8680;
        end
    endtask

    // Task to send 16-bit Q8.8 feature (MSB first)
    task send_feature(input [15:0] feat_q8_8);
        begin
            send_uart_byte(feat_q8_8[15:8]); // High Byte
            send_uart_byte(feat_q8_8[7:0]);  // Low Byte
        end
    endtask

    initial begin
        // Initialize Signals
        clk      = 0;
        rst_n    = 0;
        uart_rxd = 1;

        // Apply Reset
        #100;
        rst_n = 1;
        #500;

        // Send 8 Sample Features over UART (Q8.8 values)
        // Sample: glucose=4.2 (0x0433), m_proc_IM=9.0 (0x0900), etc.
        send_feature(16'h0433); // Feature 0
        send_feature(16'h0900); // Feature 1
        send_feature(16'h0200); // Feature 2
        send_feature(16'h009C); // Feature 3
        send_feature(16'h258D); // Feature 4
        send_feature(16'h1F00); // Feature 5
        send_feature(16'h0100); // Feature 6
        send_feature(16'h0970); // Feature 7

        // Wait for inference processing
        #50000;
        //$finish;
    end

endmodule
