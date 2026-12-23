
# ============================================================
# HDL Filelist Generator
# Target : VCS + Vivado
# Python : 3.7+
# ============================================================

PYTHON      := python3

VCS_OPTS	  ?= -full64 -kdb -debug_access+all
VLOGAN_OPTS ?= -full64 -sverilog -kdb -debug_access+all
VCS_FLAGS 	?= -full64 -sverilog -kdb -debug_access+all  \
								+v2k -timescale=1ns/1ps \
								-debug_region=cell+encrypt \
								-lca +vcs+lic+wait \
								+lint=TFIPC-L+notimingcheck +nowarnTFMPC
TOP  ?= testbench


# Set VERDI_HOME in the environment to enable FSDB PLI linking.
VERDI_HOME      ?=
VERDI_PLI_DIR   ?= $(VERDI_HOME)/share/PLI/VCS/LINUX64
VERDI_PLI_OPTS  := $(if $(VERDI_HOME),-P $(VERDI_PLI_DIR)/novas.tab $(VERDI_PLI_DIR)/pli.a,)

XILINX_VIVADO   := /mnt/hgfs/C/Xilinx/Vivado/2018.1
XLNX_LIBS 	?= $(XILINX_VIVADO)/data/verilog/src/glbl.v \
 	-y $(XILINX_VIVADO)/data/verilog/src/unisims \
	-y $(XILINX_VIVADO)/data/verilog/src/unimacro \
	-y $(XILINX_VIVADO)/data/verilog/src/retarget +libext+.v 

# Project directories
# SIM_PATH    := ./
PROJECT_NAME := RRA_JPEG_XS_CODEC_FP
PROJECT_ROOT := /mnt/hgfs/D/_GIT/$(PROJECT_NAME)
USR_PATH    := $(PROJECT_ROOT)/fpga/user/johnson
SIM_PATH    := $(USR_PATH)/sim_newkm

GEN_FLIST   := $(USR_PATH)/gen_zflist_abs.py
# GEN_FLIST   := $(USR_PATH)/gen_flist_abs.py
PYTHON_GEN := $(PYTHON) $(GEN_FLIST)
# Input filelists
FILE_LIST   := \
	 $(SIM_PATH)/FPGA_RTL_4k2k.f 
	
# Output filelist
OUT_FILE    := $(SIM_PATH)/filelist_abs.f

.PHONY: all cvt clean show folder

all: cvt

# Generate absolute-path filelist
cvt:
	$(PYTHON_GEN) --base "$(SIM_PATH)" --output "./sim.f"  $(SIM_PATH)/sim.f 	
	$(PYTHON_GEN) --base "$(SIM_PATH)" --output "./aurora_x4.f"  $(SIM_PATH)/aurora_x4.f 	
	$(PYTHON_GEN) --base "$(SIM_PATH)" --output "./aurora_mtx12.f"  $(SIM_PATH)/aurora_mtx12.f 	
	# $(PYTHON_GEN) --base "$(SIM_PATH)" --output "./FPGA_RTL_4k2k.f"  $(SIM_PATH)/FPGA_RTL_4k2k.f 	
	# $(PYTHON_GEN) --base "$(SIM_PATH)" --output "./vivado_funcsim.f"  $(SIM_PATH)/vivado_funcsim.f 	

zip:
	$(PYTHON_GEN) --base "$(SIM_PATH)" --zip "$(SIM_PATH)/sim2.zip" --zip-root "$(PROJECT_ROOT)" $(SIM_PATH)/sim.f 	

# python3 gen_flist_abs.py top.f -o out/filelist_abs.f --zip out/src.zip

verdi:
	verdi -sx -2001 -sv +notimingcheck +nowarnTFMPC $(XLNX_LIBS) \
	+incdir+$(USR_PATH)/_testbench_model \
	+incdir+$(SIM_PATH) \
	+define+LOCAL_PYTHON=\"$(PROJECT_ROOT)/python/Lena_RGB_q7_rf10/\" \
	-f ./sim.f \
	-top  $(TOP) &
	# -top tb_axis_pat &
	# -f $(USR_PATH)/secureip_cell.list.f 

elab:
	vcs $(VCS_FLAGS) $(VERDI_PLI_OPTS) $(XLNX_LIBS) \
	+incdir+$(USR_PATH)/_testbench_model \
	+incdir+$(SIM_PATH) \
	+define+LOCAL_PYTHON=\"$(PROJECT_ROOT)/python/Lena_RGB_q7_rf10/\" \
	-f $(SIM_PATH)/secureip_cell.list.f \
	-f ./sim.f \
	-top tb_axis_pat -o simv -l elab_axis_pat.log
run: elab
	./simv -l vcs_sim.log
	# -top $(TOP) -top glbl -o simv -l elab.log

verdi1:
	verdi -sx -2001 -sv +libext+.v $(XLNX_LIBS) -f $(SIM_PATH)/secureip_cell.list.f \
	-f ./aurora_x4.f \
	-top aurora_64b66bx4_TB &
go1:
	vcs $(VCS_FLAGS) $(VERDI_PLI_OPTS) $(XLNX_LIBS) -f $(SIM_PATH)/secureip_cell.list.f \
	-f ./aurora_x4.f -top aurora_64b66bx4_TB -top glbl -o simv -l elab_aurora4.log
	./simv -l vcs_sim_aurora4.log


verdi2:
	verdi -sx -2001 -sv +libext+.v \
	$(XLNX_LIBS) -f $(SIM_PATH)/secureip_cell.list.f \
	-f ./aurora_mtx12.f \
	-top aurora_64b66b_0_TB &
go2:
	vcs $(VCS_FLAGS) $(VERDI_PLI_OPTS) $(XLNX_LIBS) -f $(SIM_PATH)/secureip_cell.list.f \
	-f ./aurora_mtx12.f \
	-top aurora_64b66b_0_TB -top glbl -o simv -l elab_aurora.log
	./simv -l vcs_sim_aurora.log


var:
	# @echo "VERDI_HOME" = $(VERDI_HOME)
	# @echo "VERDI_PLI_DIR" = $(VERDI_PLI_DIR)
	# @echo "VERDI_PLI_OPTS" = $(VERDI_PLI_OPTS)
	@echo "XLNX_LIBS" = $(XLNX_LIBS)
	@echo "PROJECT_ROOT" = $(PROJECT_ROOT)
	@echo "SIM_PATH" = $(SIM_PATH)
	@echo "GEN_FLIST" = $(GEN_FLIST)
# @cat "$(OUT_FILE)"



folder:
	@#--- Create FSDB Folder ---#
	@if [ ! -d "fsdb" ]; then \
		printf "\n--- Create Waveform Folder \"fsdb\" ---\n\n"; \
		mkdir -p fsdb; \
	fi
	@#--- Create Image Folder ---#
	@if [ ! -d "monitor_img" ]; then \
		printf "\n--- Create Result Image Folder \"monitor_img\" ---\n\n"; \
		mkdir -p monitor_img; \
	fi
	@#--- Create Log Folder ---#
	@if [ ! -d "log" ]; then \
		printf "\n--- Create Log Folder \"log\" ---\n\n"; \
		mkdir -p log; \
	fi

# Remove generated filelist
clean:
	rm -f "$(OUT_FILE)"


