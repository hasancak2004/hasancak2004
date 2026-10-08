`timescale 1ns / 1ps

module frame_ring_buffer#(
        parameter DATA_WIDTH     = 8,
        parameter NUM_BINS       = 513,
        parameter CH_CNT         = 7,
        parameter BUFFER_DEPTH   = 3
    )(
        input  logic                                                   clk_i,
        input  logic                                                   rst_n_i,
        input  logic                                                   wr_en_i,
        input  logic    [CH_CNT-1:0][NUM_BINS-1:0][DATA_WIDTH-1:0]     data_i,
        
        output logic                                                   ready_o,
        output logic                                                   first_frame_o,
        
        output logic     [CH_CNT-1:0][NUM_BINS-1:0][DATA_WIDTH-1:0]    frame_prev_o,    // t-1
        output logic     [CH_CNT-1:0][NUM_BINS-1:0][DATA_WIDTH-1:0]    frame_curr_o,    // t
        output logic     [CH_CNT-1:0][NUM_BINS-1:0][DATA_WIDTH-1:0]    frame_next_o     // t+1
               
    );
    localparam PTR_W         = $clog2(BUFFER_DEPTH + 1);
    
    logic [PTR_W-1:0] frame_cnt;

    typedef logic [CH_CNT-1:0][NUM_BINS-1:0][DATA_WIDTH-1:0] frame_t;
    
    frame_t buffer_mem[BUFFER_DEPTH-1:0];
    

    
    logic [PTR_W-1:0]    wr_ptr;
    logic [PTR_W-1:0]    rd_ptr_prev;
    logic [PTR_W-1:0]    rd_ptr_curr;
    logic [PTR_W-1:0]    rd_ptr_next;
    
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if(rst_n_i == 0) begin
            wr_ptr       <= '0;     
            frame_cnt    <= '0;       
        end else if (wr_en_i == 1) begin 
            buffer_mem[wr_ptr] <= data_i;
            if(wr_ptr == BUFFER_DEPTH - 1)
                wr_ptr <= '0;
            else
                wr_ptr <= wr_ptr + 1'b1;
            if (frame_cnt < BUFFER_DEPTH)
                frame_cnt <= frame_cnt + 1'b1;      
                

            
        end
   end 
   
   always_comb begin
    
    //read pointers
    rd_ptr_next  = (wr_ptr == 0)      ? BUFFER_DEPTH - 1 : wr_ptr - 1;
    rd_ptr_curr  = (rd_ptr_next == 0) ? BUFFER_DEPTH - 1 : rd_ptr_next - 1;
    rd_ptr_prev  = (rd_ptr_curr == 0) ? BUFFER_DEPTH - 1 : rd_ptr_curr - 1;
    
    //outputs
    frame_next_o = buffer_mem[rd_ptr_next];
    frame_curr_o = buffer_mem[rd_ptr_curr];

    
    //flags
    ready_o          = (frame_cnt >= 2);
    
    first_frame_o    = (frame_cnt == 2);
    
    //zero padding
    frame_prev_o = first_frame_o ? '0 : buffer_mem[rd_ptr_prev];
   
   end
endmodule
