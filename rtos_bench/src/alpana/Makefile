# ALPANA RTOS workload.   make            -> board ELF (115200 baud, 80 MHz)
#                         make SIM=1      -> Verilator ELF (+ .hex)
#   ARCH=rv32imac ABI=ilp32  -> soft-float build (e.g. for stock E-class), see ../stock_e
CROSS ?= riscv64-unknown-elf-
CC     = $(CROSS)gcc
FRT   ?= ../freertos
ARCH  ?= rv32imafc
ABI   ?= ilp32f
FPU   ?= $(if $(findstring f,$(ABI)),1,0)
RUN_TICKS ?= $(if $(SIM),300,5000)
CTRL_PERIOD ?= 1
CPU_HZ ?= 80000000
BAUD_DIV ?= 43
PLAT_DEFS ?=
EXT   := _zicsr_zifencei
OUT   ?= build$(if $(SIM),_sim)
NAME  ?= rtos_mix_p$(CTRL_PERIOD)
CFLAGS = -march=$(ARCH)$(EXT) -mabi=$(ABI) -O2 -ffp-contract=off -fno-math-errno -ffreestanding -fno-builtin-printf \
         -nostdlib -nostartfiles -mcmodel=medany -fno-common -g \
         -I. -I../common -I../common/inc -I$(FRT)/include -I$(FRT)/portable/GCC/RISC-V \
         -I$(FRT)/portable/GCC/RISC-V/chip_specific_extensions/RISCV_MTIME_CLINT_no_extensions \
         -DCPU_HZ=$(CPU_HZ)u -DBAUD_DIV=$(BAUD_DIV)u -DRUN_TICKS=$(RUN_TICKS) -DCTRL_PERIOD=$(CTRL_PERIOD) -DconfigENABLE_FPU=$(FPU) $(if $(SIM),-DSIM) $(PLAT_DEFS)
SRC = crt0.S plat_alpana.c ../common/app.c ../common/kernels.c ../common/fmt.c \
      $(FRT)/tasks.c $(FRT)/list.c $(FRT)/queue.c $(FRT)/portable/MemMang/heap_4.c \
      $(FRT)/portable/GCC/RISC-V/port.c $(FRT)/portable/GCC/RISC-V/portASM.S

$(OUT)/$(NAME).elf: $(SRC) FreeRTOSConfig.h ../common/*.h link.ld
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -T link.ld -Wl,--no-warn-rwx-segments -Wl,-Map=$(OUT)/$(NAME).map $(SRC) -lgcc -o $@
	$(CROSS)size $@
clean:
	rm -rf build build_sim
