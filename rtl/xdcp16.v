`timescale 1ns/1ps
// Single clock throughout. External reset is asserted asynchronously and released synchronously.
module xdcp16 #(parameter CLK_HZ=25000000, BAUD=115200, BUS_HALF=125, CACHE_BITS=3)(
    input clk, reset_n, run, uart_rx,
    inout [31:0] pins,
    output bus_init, bus_clk,
    output [3:0] led,
    output [1:0] halted,
    output running
);
    reg [1:0] rst_pipe;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) rst_pipe <= 3;
        else rst_pipe <= {rst_pipe[0],1'b0};
    wire reset = rst_pipe[1];
    wire [11:0] words;
    wire [15:0] code;
    wire writing, started, boot_error;
    loader #(.DIV((CLK_HZ+BAUD/2)/BAUD)) boot(
        clk, reset, run, uart_rx, words, writing, code, started, boot_error);
    wire scanning, scan_clk;
    reg busy, serial_clk;
    reg [15:0] serial_div;
    reg [16:0] shift;
    reg [4:0] sent;
    assign bus_clk = scanning ? scan_clk : serial_clk;
    wire [31:0] used, heads, sampled;
    wire [7:0] device_type;
    wire bus_error;
    reg [4:0] selected;
    reg [31:0] out_buf, dir_buf, out_val, dir;
    assign bus_init = scanning && started && !reset;
    pinbus #(.HALF(BUS_HALF)) bus(clk, reset || !started, pins, selected,
        device_type, used, heads, scanning, scan_clk, bus_error, sampled);
    assign running = started && !scanning && !reset;
    wire hold = !running;
    genvar n;
    generate for (n=0;n<32;n=n+1) begin: pads
        assign pins[n] = running && dir[n] ? out_val[n] : 1'bz;
    end endgenerate

    wire [1:0] fetch, request, store, illegal, bad_address;
    wire [15:0] pc [0:1], address [0:1], wdata [0:1];
    reg [1:0] iready, ready, tick;
    reg [15:0] instruction, ram_data, io_data;
    reg ifault, dfault, from_io;
    generate for (n=0;n<2;n=n+1) begin: cpu
        core #(.ID(n),.CACHE_BITS(CACHE_BITS)) u(
            clk,hold,fetch[n],pc[n],iready[n],ifault,instruction,
            request[n],store[n],address[n],wdata[n],ready[n],dfault,
            from_io ? io_data : ram_data,tick[n],halted[n],illegal[n],bad_address[n]);
    end endgenerate
    assign led = {boot_error,bus_error,|bad_address,|illegal};

    wire [1:0] igrant, grant;
    arbiter ia(clk,hold,fetch,iready,igrant);
    arbiter da(clk,hold,request,ready,grant);
    wire [15:0] ip = igrant[1] ? pc[1] : pc[0];
    wire owner = grant[1];
    wire [15:0] addr = address[owner];
    wire [15:0] value = wdata[owner];
    wire wr = store[owner];
    wire ram = addr < 16'h0800;
    reg [15:0] imem [0:2047], dmem [0:2047];
    always @(posedge clk) begin
        if (writing) imem[words[10:0]] <= code;
        instruction <= imem[ip[10:0]];
        ifault <= ip >= {4'b0,words};
        iready <= igrant;
        ready <= grant;
        if (|grant && ram && wr) dmem[addr[10:0]] <= value;
        ram_data <= dmem[addr[10:0]];
        from_io <= !ram;
    end

    reg [31:0] cycles;
    reg [15:0] upper [0:1];
    reg [15:0] period, left;
    reg locked, lock_owner;
    reg [31:0] snapshot;
    always @(posedge clk) begin
        if (hold) begin
            cycles <= 0;
            upper[0] <= 0;
            upper[1] <= 0;
            period <= 0;
            left <= 0;
            tick <= 0;
            locked <= 0;
            selected <= 0;
            dir <= 0;
            out_val <= 0;
            out_buf <= 0;
            dir_buf <= 0;
            snapshot <= 0;
            busy <= 0;
            serial_clk <= 0;
        end else begin
            if (busy) begin
                if (serial_div == BUS_HALF-1) begin
                    serial_div <= 0;
                    serial_clk <= !serial_clk;
                    if (serial_clk) begin
                        shift <= {1'b0,shift[16:1]};
                        out_val[selected] <= shift[1];
                        sent <= sent + 1'b1;
                        if (sent == 16) busy <= 0;
                    end
                end else serial_div <= serial_div + 1'b1;
            end
            cycles <= cycles + 1'b1;
            if (period != 0) begin
                if (left == 1) begin
                    left <= period;
                    tick <= 3;
                end else left <= left - 1'b1;
            end
            dfault <= 0;
            if (|grant && !ram) begin
                if (wr && busy && addr >= 16'hff10) dfault <= 1;
                else if (wr) case (addr)
                    16'hff02: begin period <= value; left <= value; tick <= 0; end
                    16'hff03: if (left != 1) tick[owner] <= 0;
                    16'hff04: if (locked && owner == lock_owner) locked <= 0;
                              else dfault <= 1;
                    16'hff14: if (value > 31) dfault <= 1;
                              else selected <= value[4:0];
                    16'hff18: out_buf[15:0] <= value;
                    16'hff19: out_buf[31:16] <= value;
                    16'hff1a: dir_buf[15:0] <= value;
                    16'hff1b: dir_buf[31:16] <= value;
                    16'hff1c: begin
                        if (bus_error || |(dir_buf & (~used | heads))) dfault <= 1;
                        else begin
                            dir <= (dir & heads) | dir_buf;
                            out_val <= (out_val & heads) | (out_buf & ~heads);
                        end
                    end
                    16'hff1d: snapshot <= sampled;
                    // A high head at the first shared clock edge selects the device.
                    16'hff1e: if (!heads[selected] || bus_error || |(heads & dir & out_val)) dfault <= 1;
                              else begin
                                  busy <= 1;
                                  sent <= 0;
                                  serial_div <= 0;
                                  shift <= {value,1'b1};
                                  dir[selected] <= 1;
                                  out_val[selected] <= 1;
                              end
                    16'hff1f: if (!heads[selected] || !dir[selected]) dfault <= 1;
                              else out_val[selected] <= value[0];
                    default: dfault <= 1;
                endcase else case (addr)
                    16'hff00: begin io_data <= cycles[15:0]; upper[owner] <= cycles[31:16]; end
                    16'hff01: io_data <= upper[owner];
                    16'hff02: io_data <= period;
                    16'hff03: io_data <= {15'b0,tick[owner]};
                    16'hff04: begin
                        io_data <= {15'b0,locked};
                        if (!locked) begin locked <= 1; lock_owner <= owner; end
                    end
                    16'hff10: io_data <= used[15:0];
                    16'hff11: io_data <= used[31:16];
                    16'hff12: io_data <= heads[15:0];
                    16'hff13: io_data <= heads[31:16];
                    16'hff14: io_data <= {8'b0,device_type};
                    16'hff15: io_data <= {12'b0,led};
                    16'hff16: io_data <= snapshot[15:0];
                    16'hff17: io_data <= snapshot[31:16];
                    16'hff1e: io_data <= {15'b0,busy};
                    default: dfault <= 1;
                endcase
            end
        end
    end
endmodule

// A response lasts one cycle; mask that requester until it consumes the response.
module arbiter(input clk, reset, input [1:0] req, ack, output wire [1:0] grant);
    reg turn;
    wire [1:0] pending = req & ~ack;
    assign grant = reset ? 2'b00 : pending == 3 ? (turn ? 2'b10 : 2'b01) : pending;
    always @(posedge clk)
        if (reset) turn <= 0;
        else if (|grant) turn <= grant[0];
endmodule
