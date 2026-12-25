`timescale 1ns/1ps
module core #(parameter ID = 0, CACHE_BITS = 3)(
    input clk, reset,
    output wire fetch,
    output reg [15:0] pc,
    input iready, ifault,
    input [15:0] instruction,
    output wire request,
    output reg store,
    output reg [15:0] address, wdata,
    input ready, dfault,
    input [15:0] rdata,
    input tick,
    output wire halted,
    output reg illegal, bad_address
);
    localparam LOOKUP=0, EXEC=1, ACCESS=2, SLEEP=3, STOP=4;
    reg [2:0] state;
    reg [15:0] regs [0:7];
    reg [15:0] ir;
    wire [2:0] d = ir[11:9];
    wire [2:0] s = ir[8:6];
    wire [15:0] a = d == 0 ? 16'b0 : regs[d];
    wire [15:0] b = s == 0 ? 16'b0 : regs[s];
    wire [15:0] imm = {{7{ir[8]}}, ir[8:0]};
    wire [15:0] next_pc = pc + 1'b1;
    localparam LINES = 1 << CACHE_BITS;
    reg [LINES-1:0] valid;
    reg [15:CACHE_BITS] tags [0:LINES-1];
    reg [15:0] cache [0:LINES-1];
    wire [CACHE_BITS-1:0] index = pc[CACHE_BITS-1:0];
    wire hit = valid[index] && tags[index] == pc[15:CACHE_BITS];
    assign fetch = state == LOOKUP && !hit;
    assign request = state == ACCESS;
    assign halted = state == STOP;

    reg [15:0] result;
    always @* begin
        case (ir[3:0])
            0: result = b;
            1: result = a + b;
            2: result = a - b;
            3: result = a & b;
            4: result = a | b;
            5: result = a ^ b;
            6: result = {b[14:0],1'b0};
            7: result = {1'b0,b[15:1]};
            8: result = {b[15],b[15:1]};
            9: result = {15'b0,a < b};
            10: result = {15'b0,$signed(a) < $signed(b)};
            11: result = {15'b0,a == b};
            default: result = ~b;
        endcase
    end

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            pc <= 0;
            state <= LOOKUP;
            valid <= 0;
            illegal <= 0;
            bad_address <= 0;
            for (i=0; i<8; i=i+1) regs[i] <= 0;
        end else case (state)
            LOOKUP: begin
                if (hit) begin
                    ir <= cache[index];
                    state <= EXEC;
                end else if (iready) begin
                    if (ifault) begin
                        bad_address <= 1;
                        state <= STOP;
                    end else begin
                        cache[index] <= instruction;
                        tags[index] <= pc[15:CACHE_BITS];
                        valid[index] <= 1;
                        ir <= instruction;
                        state <= EXEC;
                    end
                end
            end
            EXEC: begin
                state <= LOOKUP;
                pc <= next_pc;
                case (ir[15:12])
                    0: case (ir[11:0])
                        0: ;
                        1: state <= STOP;
                        2: if (!tick) state <= SLEEP;
                        default: begin illegal <= 1; state <= STOP; end
                    endcase
                    1: regs[d] <= imm;
                    2: regs[d] <= {ir[7:0],a[7:0]};
                    3: regs[d] <= a + imm;
                    4: if (ir[5:0] <= 12) regs[d] <= result;
                       else begin illegal <= 1; state <= STOP; end
                    5,6: begin
                        store <= ir[15:12] == 6;
                        address <= b + {{10{ir[5]}},ir[5:0]};
                        wdata <= a;
                        state <= ACCESS;
                    end
                    7: if (a == 0) pc <= next_pc + imm;
                    8: if (a != 0) pc <= next_pc + imm;
                    9: pc <= {4'b0,ir[11:0]};
                    10: begin regs[d] <= next_pc; pc <= b; end
                    11: regs[d] <= ID;
                    default: begin illegal <= 1; state <= STOP; end
                endcase
            end
            ACCESS: if (ready) begin
                if (dfault) begin bad_address <= 1; state <= STOP; end
                else begin
                    if (!store) regs[d] <= rdata;
                    state <= LOOKUP;
                end
            end
            SLEEP: if (tick) state <= LOOKUP;
            default: state <= STOP;
        endcase
    end
endmodule
