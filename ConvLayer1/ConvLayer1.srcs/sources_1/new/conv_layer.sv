`timescale 1ns / 1ps

//1) Module Definition
module conv_layer #(
    parameter DATA_W       = 8,
    parameter NUM_BINS     = 513,
    parameter CH_CNT       = 7,
    parameter KERNEL_H     = 3,
    parameter KERNEL_W     = 5,
    parameter L1_CH_IN     = 3,
    parameter L1_CH_OUT    = 32,
    parameter ACC_W        = 32
    
    )(
    input  logic                                               clk_i,
    input  logic                                               rst_n_i,
    
    input  logic                                               valid_i,
    input  logic                                               enable_i,
    output logic                                               valid_o,
    
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    reX_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    imX_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    reY_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    imY_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    reZ_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    imZ_i,
    input  logic [NUM_BINS-1:0][DATA_W-1:0]                    amp_i,
    
    output logic [L1_CH_OUT-1:0][NUM_BINS-1:0][DATA_W-1:0]     imH_o,
    output logic [L1_CH_OUT-1:0][NUM_BINS-1:0][DATA_W-1:0]     reH_o
    
    );
//2) State Enumeration Definitions   
    typedef enum logic[1:0]{
        IDLE          = 2'd0,
        WAIT_FRAME    = 2'd1,
        COMPUTE       = 2'd2,
        DONE          = 2'd3
    }state_type;
    
    state_type    current_state, next_state;
    
//3) Signals and localparams 
  
    typedef logic [CH_CNT-1:0][NUM_BINS-1:0][DATA_W-1:0] frame_t;

//4) frame Ring Buffer / Module Instantation
    frame_t din_frame;
    frame_t frame_prev, frame_curr, frame_next;
    frame_t frames [KERNEL_H-1:0];
    assign frames[0] = frame_prev; // t-1
    assign frames[1] = frame_curr; // t
    assign frames[2] = frame_next; // t+1

    assign din_frame[0] = reX_i;
    assign din_frame[1] = imX_i;
    assign din_frame[2] = reY_i;
    assign din_frame[3] = imY_i;
    assign din_frame[4] = reZ_i;
    assign din_frame[5] = imZ_i;
    assign din_frame[6] = amp_i;
    
    logic buffer_ready;
    logic first_frame;
    
    frame_ring_buffer #(
        .DATA_WIDTH   (DATA_W),
        .NUM_BINS     (NUM_BINS),
        .CH_CNT       (CH_CNT),
        .BUFFER_DEPTH (KERNEL_H)
    ) u_ring_buffer (
        .clk_i         (clk_i),
        .rst_n_i       (rst_n_i),
        .wr_en_i       (valid_i),
        .data_i        (din_frame),
        .ready_o       (buffer_ready),
        .first_frame_o (first_frame),
        .frame_prev_o  (frame_prev),
        .frame_curr_o  (frame_curr),
        .frame_next_o  (frame_next)
    );
        
//5) Window Generator
    // 5.1) signals and types

    typedef logic [KERNEL_H-1:0][KERNEL_W-1:0][CH_CNT-1:0][DATA_W-1:0] window_t;
    window_t window_data;
    
    localparam BIN_CNT_W = $clog2(NUM_BINS);
    logic [BIN_CNT_W-1:0] bin_cnt;
    
    logic compute_en, bin_cnt_done;
    
    
    
    
    
    // 5.2) f bin counter/always_ff
    assign bin_cnt_done = bin_cnt == NUM_BINS - 1;
    
    always_ff@(posedge clk_i or negedge rst_n_i)begin
        if(!rst_n_i)
            bin_cnt <= '0;
        else begin
            if (compute_en)begin
                bin_cnt <= (bin_cnt_done) ? '0 : bin_cnt + 1'b1;  
            end else if(compute_en == 0) begin
                bin_cnt <= '0;
            end 
        end 
    end

    
    // 5.3) floating window and border control / always_comb
    // centeral frequency always exists, check the first and last 2 for border: beginning and the end
    
    always_comb begin
        //default reset
        window_data = '0;
        
        for(int h = 0; h < KERNEL_H; h++) begin
            for(int ch = 0; ch < CH_CNT; ch++)begin
                
            // w = 0 -> (f-2)
                if(bin_cnt < 2)
                    window_data[h][0][ch] = '0;
                else
                    window_data[h][0][ch] = frames[h][ch][bin_cnt - 2];
                
            // w = 1 -> (f-1)
                if(bin_cnt < 1)
                    window_data[h][1][ch] = '0;
                else
                    window_data[h][1][ch] = frames[h][ch][bin_cnt - 1];
                
            
            // w = 2 -> (f)
                window_data[h][2][ch] = frames[h][ch][bin_cnt];
                
            
            // w = 3 -> (f+1)
                if(bin_cnt > NUM_BINS - 2)
                    window_data[h][3][ch] = '0;
                else
                    window_data[h][3][ch] = frames[h][ch][bin_cnt + 1];
                
                
            // w = 4 -> (f+2)
                if(bin_cnt> NUM_BINS - 3)
                    window_data[h][4][ch] = '0;
                else
                    window_data[h][4][ch] = frames[h][ch][bin_cnt + 2];
                
        
            end
        end
    end
    
    

//6) Weight Storage/ ROM
    //6.1)

    typedef logic signed [DATA_W-1:0] weight_t;
    
    weight_t weights [L1_CH_OUT-1:0][KERNEL_H-1:0][KERNEL_W-1:0][CH_CNT-1:0];
    
    
        //6.2)
    
    initial begin
        //$readmemh("conv1_weights.mem", weights);
        
        //dummy init
        for(int f = 0; f < L1_CH_OUT; f++) begin
            for(int h = 0; h<  KERNEL_H; h++)begin
                for(int w = 0; w<KERNEL_W; w++)begin  
                    for(int ch = 0; ch < CH_CNT; ch++)begin
                    weights[f][h][w][ch] = 8'sd1; //1
                    end
                end
            end
        end
    end
    
    
    //7) MAC & Adder Tree (Pipelined)
        //7.1) Type definitons and internal-signals
    typedef logic signed [15:0]                 prod_t;         // INT8 x INT8 = 16 bit
    typedef logic signed [ACC_W-1:0]            acc_t;          //32-bit accumulator
        //1
    acc_t stage1_comb [L1_CH_OUT-1:0][KERNEL_H-1:0][KERNEL_W-1:0];
    acc_t stage1_reg  [L1_CH_OUT-1:0][KERNEL_H-1:0][KERNEL_W-1:0];
    
        //2
    acc_t stage2_comb [L1_CH_OUT-1:0];
    acc_t conv_out    [L1_CH_OUT-1:0];
    
        // We have  3 time and 5 frequency slots on 1 window.
        //1st Phase
        // We multiply the components of each cell with their weights paralelly(1 time - 1 frequency per cell)
        //and then summ them all 
        //We have 7 values (X-Y-Z pairs and Amplitude)
        
    always_comb begin
        for(int f = 0; f < L1_CH_OUT; f++) begin
            for(int h = 0; h<  KERNEL_H; h++)begin
                for(int w = 0; w<KERNEL_W; w++)begin  
                    stage1_comb[f][h][w] = '0;
                    for(int ch = 0; ch < CH_CNT; ch++)begin
                        stage1_comb[f][h][w] = stage1_comb[f][h][w] + 
                            (acc_t'($signed(window_data[h][w][ch])) * acc_t'(weights[f][h][w][ch]));
                    end
                end
            end
        end
    end    
    
          //1st Phase Pipeline Register
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            for (int f = 0; f < L1_CH_OUT; f++) begin
                for (int h = 0; h < KERNEL_H; h++) begin
                    for (int w = 0; w < KERNEL_W; w++) begin
                        stage1_reg[f][h][w] <= '0;
                    end
                end
            end
        end else if (compute_en) begin
            stage1_reg <= stage1_comb;
        end else begin
            for (int f = 0; f < L1_CH_OUT; f++) begin
                for (int h = 0; h < KERNEL_H; h++) begin
                    for (int w = 0; w < KERNEL_W; w++) begin
                        stage1_reg[f][h][w] <= '0;
                    end
                end
            end
        end
    end
    
        //2nd Phase: summation of 15 cells
    always_comb begin
        for (int f = 0; f < L1_CH_OUT; f++) begin
            stage2_comb[f] = '0;
            for (int h = 0; h < KERNEL_H; h++) begin
                for (int w = 0; w < KERNEL_W; w++) begin
                    stage2_comb[f] = stage2_comb[f] + stage1_reg[f][h][w];
                end
            end
        end
    end
        //2nd Phase Pipeline
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            for (int f = 0; f < L1_CH_OUT; f++) begin
                conv_out[f] <= '0;
            end
        end else if (compute_en) begin
            conv_out <= stage2_comb;
        end else begin
            for (int f = 0; f < L1_CH_OUT; f++) begin
                conv_out[f] <= '0;
            end
        end
    end

//8)GLU Activation w/ Sigmoid LUT
// =========================================================================
// 8) GLU Aktivasyonu ve INT8 Doyum (SigmoidSymLut ile)
// =========================================================================

// 8.1) Signal definitions
logic signed [15:0] sigmoid_x_in   [L1_CH_OUT-1:0];
logic        [7:0]  sigmoid_y_out  [L1_CH_OUT-1:0];

// pipeline reg.
logic signed [ACC_W-1:0] conv_linear_d1 [L1_CH_OUT-1:0];

// GLU mult. and sat. signals
logic signed [ACC_W+8-1:0] glu_prod [L1_CH_OUT-1:0];
logic signed [DATA_W-1:0]  glu_sat  [L1_CH_OUT-1:0];

// 8.2)  (32-bit ACC -> 16-bit Q8.8)
always_comb begin
    for (int f = 0; f < L1_CH_OUT; f++) begin
        // Dinamik aral??? Q8.8'e göre scale ediyoruz:
        // Ta?ma kontrolü:
        if (conv_out[f] > 32'sd32767)
            sigmoid_x_in[f] = 16'sh7FFF;
        else if (conv_out[f] < -32'sd32768)
            sigmoid_x_in[f] = 16'sh8000;
        else
            sigmoid_x_in[f] = conv_out[f][15:0];
    end
end

// 8.3) 32  Parallel Sigmoid LUT 
genvar gi;
generate
    for (gi = 0; gi < L1_CH_OUT; gi++) begin : gen_sigmoid_luts
        SigmoidSymLut u_sigmoid (
            .clk   (clk_i),
            .rst_n (rst_n_i),
            .x_in  (sigmoid_x_in[gi]),
            .y_out (sigmoid_y_out[gi])
        );
    end
endgenerate

// 8.4) pipeline synchr.
always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
        conv_linear_d1 <= '{default: '0};
    end else if (compute_en) begin
        conv_linear_d1 <= conv_out;
    end else begin
        conv_linear_d1 <= '{default: '0};
    end
end

// 8.5)(A * Sigmoid) ve INT8 Saturation (always_comb)
always_comb begin
    for (int f = 0; f < L1_CH_OUT; f++) begin
        // conv_linear_d1: signed 32-bit
        // sigmoid_y_out: unsigned 8-bit [0..255] (1.0 = 255)
        // (A * sigmoid) >>> 8
        glu_prod[f] = (conv_linear_d1[f] * $signed({1'b0, sigmoid_y_out[f]})) >>> 8;

        // INT8 Doyum ([-128, 127])
        if (glu_prod[f] > 32'sd127)
            glu_sat[f] = 8'sd127;
        else if (glu_prod[f] < -32'sd128)
            glu_sat[f] = -8'sd128;
        else
            glu_sat[f] = glu_prod[f][DATA_W-1:0];
    end
end 

//9) Pipeline and FSM Logic
// =========================================================================
// 9) FSM, Pipeline Latency Alignment, and Output Buffering
// =========================================================================

    // 9.1) Pipeline Latency Shift Registers (3 Cycles: Stage1 -> Stage2 -> GLU)
    logic [BIN_CNT_W-1:0] bin_cnt_d1, bin_cnt_d2, bin_cnt_d3;
    logic compute_en_d1, compute_en_d2, compute_en_d3;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            bin_cnt_d1    <= '0;
            bin_cnt_d2    <= '0;
            bin_cnt_d3    <= '0;
            compute_en_d1 <= 1'b0;
            compute_en_d2 <= 1'b0;
            compute_en_d3 <= 1'b0;
        end else begin
            bin_cnt_d1    <= bin_cnt;
            bin_cnt_d2    <= bin_cnt_d1;
            bin_cnt_d3    <= bin_cnt_d2;
            compute_en_d1 <= compute_en;
            compute_en_d2 <= compute_en_d1;
            compute_en_d3 <= compute_en_d2;
        end
    end

    // 9.2) Output Buffering ([L1_CH_OUT][NUM_BINS][DATA_W])
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            reH_o <= '{default: '0};
            imH_o <= '{default: '0};
        end else if (compute_en_d3) begin
            for (int f = 0; f < L1_CH_OUT; f++) begin
                reH_o[f][bin_cnt_d3] <= glu_sat[f];
                imH_o[f][bin_cnt_d3] <= glu_sat[f];
            end
        end
    end

    // 9.3) FSM & Control
    logic [1:0] pipe_drain_cnt;

    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            current_state  <= IDLE;
            pipe_drain_cnt <= '0;
        end else begin
            current_state <= next_state;
            if (current_state == COMPUTE && bin_cnt_done) begin
                pipe_drain_cnt <= 2'd3;
            end else if (pipe_drain_cnt > 0) begin
                pipe_drain_cnt <= pipe_drain_cnt - 1'b1;
            end
        end
    end

    always_comb begin
        next_state = current_state;
        compute_en = 1'b0;
        valid_o    = 1'b0;

        case (current_state)
            IDLE: begin
                if (enable_i)
                    next_state = WAIT_FRAME;
            end

            WAIT_FRAME: begin
                if (buffer_ready && enable_i)
                    next_state = COMPUTE;
            end

            COMPUTE: begin
                compute_en = 1'b1;
                if (bin_cnt_done && (pipe_drain_cnt == 2'd1))
                    next_state = DONE;
            end

            DONE: begin
                valid_o    = 1'b1;
                next_state = WAIT_FRAME;
            end

            default: next_state = IDLE;
        endcase
    end
endmodule


