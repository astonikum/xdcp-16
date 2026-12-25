`timescale 1ns/1ps
module tb;
    reg clk=0, reset_n=0, run=0, rx=1;
    always #5 clk = ~clk;
    tri0 [31:0] pins;
    wire init, sclk, running;
    wire [3:0] led;
    wire [1:0] halted;
    localparam DIV=16;
    xdcp16 #(.CLK_HZ(115200*DIV),.BUS_HALF(5)) dut(
        clk, reset_n, run, rx, pins, init, sclk, led, halted, running);
    reg [31:0] mask, heads, dev;
    reg malformed;
    assign pins = init ? dev : 32'bz;
    integer slot, serial, hits, locks;
    reg [16:0] address;
    // P5..P8: type 42; adjacent P9 and isolated P31: FF.
    always @(posedge init) begin
        dev = mask;
        @(negedge sclk);
        dev = malformed ? mask : mask & ~heads;
        for (slot=0;slot<8;slot=slot+1) begin
            @(negedge sclk);
            dev = mask;
            if (heads[5]) dev[5] = (8'h42 >> slot) & 1;
        end
        @(negedge sclk);
        dev = mask;
    end
    always @(posedge sclk) if (running) begin
        address[serial] = pins[5];
        serial = serial + 1;
        if (pins[8:6] !== 0 || pins[9] !== 0) $fatal(1,"address leaked");
    end
    always @(posedge clk) if (running) begin
        if (dut.cpu[0].u.state == 0 && dut.cpu[0].u.hit) hits = hits+1;
        if (dut.grant && dut.addr == 'hff04 && !dut.wr && !dut.locked) locks = locks+1;
    end
    task restart;
        begin
            @(negedge clk); run=0; reset_n=0; rx=1;
            repeat (5) @(negedge clk);
            reset_n=1; serial=0; hits=0; locks=0;
            mask=32'h800003e0; heads=32'h80000220; malformed=0;
            repeat (8) @(negedge clk);
        end
    endtask
    task send;
        input [7:0] b;
        integer j;
        begin
            rx=0; repeat (DIV) @(negedge clk);
            for (j=0;j<8;j=j+1) begin
                rx=b[j]; repeat (DIV) @(negedge clk);
            end
            rx=1; repeat (DIV) @(negedge clk);
        end
    endtask
    task word;
        input [15:0] w;
        begin send(w[7:0]); send(w[15:8]); end
    endtask
    task execute;
        input [3:0] expected;
        begin
            run=1;
            wait (running && halted == 3);
            @(negedge clk);
            if (led !== expected) $fatal(1,"LED=%b expected=%b",led,expected);
        end
    endtask
    integer fd, b;
    initial begin
        #10000000;
        $fatal(1,"timeout pc=%h,%h led=%b",dut.pc[0],dut.pc[1],led);
    end
    initial begin
        restart();
        fd=$fopen("build/firmware.bin","rb");
        if (!fd) $fatal(1,"missing image");
        b=$fgetc(fd);
        while (b >= 0) begin send(b); b=$fgetc(fd); end
        $fclose(fd);
        execute(0);
        if (dut.used !== mask || dut.heads !== heads || dut.device_type !== 8'h42)
            $fatal(1,"scan %h %h type=%h",dut.used,dut.heads,dut.device_type);
        if (serial != 17 || address !== {16'h1234,1'b1} || pins !== 32'h160)
            $fatal(1,"frame=%h edges=%0d pins=%h",address,serial,pins);
        if (dut.dmem[0] !== 10 || dut.dmem[1] !== 10 || dut.dmem[2] !== 20 ||
            hits == 0 || locks != 2 || dut.locked !== 0 || dut.tick !== 0 || dut.cycles < 25000)
            $fatal(1,"RAM=%h %h %h hits=%d locks=%d",dut.dmem[0],dut.dmem[1],dut.dmem[2],hits,locks);
        $display("PASS Ion -> UART -> dual core, cache, timer, lock, P5 address + GPIO");
        restart(); mask='1; heads=1; word(1); execute(0);
        if (dut.used !== '1 || dut.heads !== 1 || dut.device_type !== 255) $fatal(1,"full bus");
        restart(); mask=0; heads=0; word(1); execute(0);
        if (dut.used !== 0) $fatal(1,"empty bus");
        restart(); word('hffff); execute(1);
        restart(); word('h9001); execute(2);
        restart(); word('h1300); word('h1407); word('h6454); word('h645e); word(1); execute(2);
        if (serial != 0 || dut.dir !== 0) $fatal(1,"P7 cannot address");
        // Only core 0 sends. P5 remains high, so a new P9 frame must be refused.
        restart(); word('hb200); word('h820b); word('h1300);
        word('h1405); word('h6454); word('h645e);
        word('h565e); word('h87fe); word('h645f);
        word('h1409); word('h6454); word('h645e); word(1); execute(2);
        if (serial != 17 || pins[5] !== 1) $fatal(1,"multiple heads selected");
        restart(); malformed=1; word(1); execute(4);
        restart(); send(1); run=1; repeat(12) @(negedge clk);
        if (led !== 8 || running) $fatal(1,"partial word");
        restart(); rx=0; repeat(12*DIV) @(negedge clk);
        if (led !== 8 || running) $fatal(1,"bad stop bit");
        $display("PASS full/empty bus, invalid head, bounds, all error LEDs");
        $finish;
    end
endmodule
