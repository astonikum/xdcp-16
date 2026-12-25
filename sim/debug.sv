`timescale 1ns/1ps
// Interactive testbench. Advance only on commands from debug.py.
module debug;
    reg clk=0, reset_n=0;
    always #20 clk = ~clk;
    tri0 [31:0] pins;
    wire init, sclk, running;
    wire [3:0] led;
    wire [1:0] halted;
    xdcp16 dut(clk,reset_n,1'b0,1'b1,pins,init,sclk,led,halted,running);

    // P5..P8 (42), P9 (FF), P14..P31 (D1 display).
    reg [31:0] dev;
    assign pins = init ? dev : 32'bz;
    always @* begin
        dev = 32'hffffc3e0;
        case (dut.bus.slot)
            1: dev = 32'hffff81c0;
            2,3,4,5,6,7,8,9: begin
                dev[5] = (8'h42 >> (dut.bus.slot-2)) & 1;
                dev[14] = (8'hd1 >> (dut.bus.slot-2)) & 1;
            end
        endcase
    end
    reg [16:0] frame=0;
    reg [4:0] edges=0;
    reg enabled=0, ack=0;
    assign pins[15] = !init && enabled ? ack : 1'bz;
    always @(posedge sclk) if (running) begin
        frame = {pins[14],frame[16:1]};
        edges = edges+1;
        if (edges==17) edges=0;
    end
    always @(negedge sclk) if (running && edges==0 && frame[0]) begin
        enabled = frame[16:1]==16'hd001;
    end
    always @(posedge clk) if (enabled && edges==0 && !sclk) begin
        if (pins[14] && !ack && dut.dir[31:16]==16'hffff) begin
            $display("D %h",pins[31:16]);
            ack <= 1;
        end else if (!pins[14]) ack <= 0;
    end
    wire [2:0] stage [0:1];
    wire [15:0] ir [0:1], regs [0:1][0:7], cache [0:1][0:7];
    wire [12:0] tags [0:1][0:7];
    wire [7:0] valid [0:1];
    integer hits [0:1], misses [0:1], retired [0:1];
    genvar c, k;
    generate for(c=0;c<2;c=c+1) begin: probe
        assign stage[c] = dut.cpu[c].u.state;
        assign ir[c] = dut.cpu[c].u.ir;
        assign valid[c] = dut.cpu[c].u.valid;
        for(k=0;k<8;k=k+1) begin: bank
            assign regs[c][k] = k==0 ? 16'b0 : dut.cpu[c].u.regs[k];
            assign cache[c][k] = dut.cpu[c].u.cache[k];
            assign tags[c][k] = dut.cpu[c].u.tags[k];
        end
        always @(posedge clk) begin
            if (!running) begin hits[c]<=0; misses[c]<=0; retired[c]<=0; end
            else begin
                if (stage[c]==0 && dut.cpu[c].u.hit) hits[c]<=hits[c]+1;
                if (dut.igrant[c]) misses[c]<=misses[c]+1;
                if ((stage[c]==1 && ir[c][15:12]!=5 && ir[c][15:12]!=6 &&
                     (ir[c]!=2 || dut.tick[c])) || (stage[c]==2 && dut.ready[c] && !dut.dfault) ||
                    (stage[c]==3 && dut.tick[c])) retired[c]<=retired[c]+1;
            end
        end
    end endgenerate
    integer j, i, fd, size, count, core, target, base, steps, before_count, stop_now;
    reg [7:0] image [0:4095];
    initial begin
        fd=$fopen("build/firmware.bin","rb");
        size=$fread(image,fd);
        $fclose(fd);
        repeat(5) @(negedge clk);
        reset_n=1;
        repeat(4) @(negedge clk);
        for (i=0;i<size/2;i=i+1) dut.imem[i]={image[i*2+1],image[i*2]};
        dut.boot.words=size/2;
        dut.boot.started=1;
        wait(running);
        @(negedge clk);
        forever begin
            if ($fscanf(32'h80000000,"%d %d %d %d",count,core,target,base)!=4) $finish;
            steps=0;
            stop_now=0;
            before_count=retired[core];
            while (steps<count && !stop_now && halted!=3) begin
                @(negedge clk);
                steps=steps+1;
                if (target==-2 && (retired[core]!=before_count || halted[core])) stop_now=1;
                if (target>=0 && stage[core]==1 && dut.pc[core]==target) stop_now=1;
            end
            $write("S %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h ",
                steps,stop_now,dut.cycles,led,dut.period,dut.left,dut.tick,dut.locked,dut.lock_owner,
                pins,dut.dir,dut.used,dut.heads,dut.selected,dut.busy,sclk);
            for(j=0;j<2;j=j+1) begin
                $write("%h %h %h %h %h %h %h %h ",stage[j],dut.pc[j],ir[j],retired[j],hits[j],misses[j],valid[j],dut.address[j]);
                for(i=0;i<8;i=i+1) $write("%h %h %h ",regs[j][i],tags[j][i],cache[j][i]);
            end
            for(i=base;i<base+32;i=i+1) $write("%h ",dut.dmem[i]);
            $display("");
            $fflush();
        end
    end
endmodule
