`timescale 1ns/1ps
// INIT = presence, start, 8 data bits (LSB first), stop. Pull down unused pins.
module pinbus #(parameter HALF = 125)(
    input clk, reset,
    input [31:0] pins,
    input [4:0] select_pin,
    output wire [7:0] device_type,
    output reg [31:0] used, heads,
    output reg init, bus_clk, error,
    output wire [31:0] sampled
);
    reg [31:0] meta, capture;
    reg [31:0] types [0:7];
    reg [15:0] divider;
    reg [3:0] slot;
    wire [31:0] starts = used & ~capture;
    // P0 is on the left. Additional heads can delimit adjacent devices.
    wire [31:0] first = used & ~{used[30:0],1'b0};
    genvar bit_no;
    generate for (bit_no=0;bit_no<8;bit_no=bit_no+1) begin: read_id
        assign device_type[bit_no] = types[bit_no][select_pin];
    end endgenerate
    assign sampled = capture;
    always @(posedge clk) begin
        meta <= pins;
        capture <= meta;
        if (reset) begin
            slot <= 0;
            init <= 1;
            bus_clk <= 0;
            divider <= 0;
            error <= 0;
            used <= 0;
            heads <= 0;
        end else if (init) begin
            if (divider == HALF-1) begin
                divider <= 0;
                bus_clk <= !bus_clk;
                if (bus_clk) begin
                    slot <= slot + 1'b1;
                    if (slot == 10) init <= 0;
                end else case (slot)
                    0: used <= capture;
                    1: begin
                        heads <= starts;
                        if (|(first & capture) || |(capture & ~used)) error <= 1;
                    end
                    10: if (capture != used) error <= 1;
                    default: begin
                        types[slot-2] <= capture & heads;
                        if ((capture & ~heads) != (used & ~heads)) error <= 1;
                    end
                endcase
            end else divider <= divider + 1'b1;
        end
    end
endmodule
