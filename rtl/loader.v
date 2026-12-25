`timescale 1ns/1ps
// Raw UART 8N1 -> consecutive little-endian words. Reset begins a new image.
module loader #(parameter DIV = 217, AW = 11)(
    input clk, reset, run, rx,
    output reg [AW:0] words,
    output wire write_en,
    output wire [15:0] data,
    output reg started, error
);
    reg [1:0] sync_rx, sync_run;
    reg [15:0] delay_count;
    reg [3:0] phase;
    reg [7:0] shift, low;
    reg half;
    wire byte_ok = phase == 10 && delay_count == 0 && sync_rx[1];
    assign write_en = !reset && !error && !started && !sync_run[1] &&
                      byte_ok && half && !words[AW];
    assign data = {shift, low};

    always @(posedge clk) begin
        if (reset) begin
            sync_rx <= 3;
            sync_run <= 0;
            phase <= 0;
            half <= 0;
            words <= 0;
            error <= 0;
            started <= 0;
        end else begin
            sync_rx <= {sync_rx[0], rx};
            sync_run <= {sync_run[0], run};
            if (!error && !started) begin
                if (sync_run[1]) begin
                    if (half || phase != 0 || !sync_rx[1] || words == 0)
                        error <= 1;
                    else started <= 1;
                end else if (phase == 0) begin
                    if (!sync_rx[1]) begin
                        phase <= 1;
                        delay_count <= DIV/2-1;
                    end
                end else if (delay_count != 0) begin
                    delay_count <= delay_count - 1'b1;
                end else begin
                    delay_count <= DIV-1;
                    phase <= phase + 1'b1;
                    case (phase)
                        1: if (sync_rx[1]) phase <= 0;
                        10: begin
                            phase <= 0;
                            if (!sync_rx[1] || words[AW]) error <= 1;
                            else begin
                                half <= !half;
                                if (half) words <= words + 1'b1;
                                else low <= shift;
                            end
                        end
                        default: shift <= {sync_rx[1], shift[7:1]};
                    endcase
                end
            end
        end
    end
endmodule
