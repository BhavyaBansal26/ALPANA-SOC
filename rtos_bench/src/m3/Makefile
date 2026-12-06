CC   = arm-none-eabi-gcc
FRT ?= ../freertos
RUN_TICKS ?= 2000
CTRL_PERIOD ?= 1
CFLAGS = -mcpu=cortex-m3 -mthumb -mfloat-abi=soft -O2 -ffp-contract=off -fno-math-errno -ffreestanding \
         -fno-builtin-printf -nostdlib -nostartfiles -fno-common -g \
         -I. -I../common -I../common/inc -I$(FRT)/include -I$(FRT)/portable/GCC/ARM_CM3 -DRUN_TICKS=$(RUN_TICKS) -DCTRL_PERIOD=$(CTRL_PERIOD)
SRC = startup.c plat_m3.c ../common/app.c ../common/kernels.c ../common/fmt.c \
      $(FRT)/tasks.c $(FRT)/list.c $(FRT)/queue.c $(FRT)/portable/MemMang/heap_4.c $(FRT)/portable/GCC/ARM_CM3/port.c
build/rtos_mix_p$(CTRL_PERIOD).elf: $(SRC) FreeRTOSConfig.h ../common/*.h link.ld
	@mkdir -p build
	$(CC) $(CFLAGS) -T link.ld -Wl,--no-warn-rwx-segments $(SRC) -lgcc -o $@
	arm-none-eabi-size $@
run: build/rtos_mix_p$(CTRL_PERIOD).elf
	timeout 600 qemu-system-arm -M mps2-an385 -cpu cortex-m3 -nographic -monitor none -serial stdio \
	  -icount shift=4,sleep=off -semihosting-config enable=on,target=native -kernel $<
