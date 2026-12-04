# Building TRIPOS for the Mega Micros SBC3 (68030), and (below) the
# original targets that package this archive.
#
# make            everything: the boot image and the TRIPOS disc image
#                 (sbc3/work/stage3/tripos3.srec, tripos-disc.img)
# make help       the targets and settings
#
# Needs: the host Cintcode BCPL system (CINTCODE), the SBC3 repo's BCPL
# tree with sial-68k's TRIPOS switch (SBC3_BCPL), Python 3, and vasm
# (vasmm68k_mot) or the GNU m68k binutils. With qemu-m68k and the GNU
# binutils, each stage is tested under qemu before its board image is
# made. See sbc3/README.md.

CINTCODE    ?= $(HOME)/src/Cintpos/ATTIC/BCPL/cintcode
SBC3_BCPL   ?= $(HOME)/src/mega-micros/src/diskimages/src/bcpl
DISC_BLOCKS ?= 65536
# QEMU=no skips the qemu tests; QEMU_GUEST_BASE is qemu-m68k's -B
# (default 0x100000000; see sbc3/README.md)
export QEMU QEMU_GUEST_BASE

P   := sbc3
W   := $(P)/work
SRC := $(CURDIR)

KERNEL := $(wildcard $(P)/kernel/*)
STUBS  := $(wildcard $(P)/stubs/*) $(wildcard $(P)/patches/*)

.PHONY: sbc3 help tools convert objects stage1 stage2 stage3 clean \
        archive pub sshpubd sshpube dosd dose

sbc3: stage3
	@echo
	@echo "Boot image: $(W)/stage3/tripos3.srec (Mega-DOS: load, then go)"
	@echo "        or: $(W)/stage3/tripos, a Mega-DOS program: put it in bin"
	@echo "            on a FAT partition of the card, and type tripos"
	@echo "Disc image: $(W)/stage3/tripos-disc.img ($(DISC_BLOCKS) blocks):"
	@echo "  write it to the CF card's TRIPOS partition (MBR, type 7f), e.g."
	@echo "  sudo dd if=$(W)/stage3/tripos-disc.img of=/dev/sdX1 bs=512 conv=fsync"

help:
	@echo
	@echo "TRIPOS for the SBC3:"
	@echo "make            the boot image and disc image (= make stage3)"
	@echo "make convert    convert and compile the BCPL sources (sbc3/build.sh)"
	@echo "make objects    68030 TRIPOS object files (sbc3/objects.sh)"
	@echo "make stage1     the stage 1 test (BLIB under Mega-DOS)"
	@echo "make stage2     the stage 2 test and CLI (tasks, no disc)"
	@echo "make stage3     TRIPOS with the CF disc, and the disc image"
	@echo "make clean      remove sbc3/work"
	@echo "Settings (make VAR=value):"
	@echo "  CINTCODE=$(CINTCODE)"
	@echo "  SBC3_BCPL=$(SBC3_BCPL)"
	@echo "  DISC_BLOCKS=$(DISC_BLOCKS)"
	@echo "  QEMU=no         skip the qemu tests"
	@echo "  QEMU_GUEST_BASE=...  qemu-m68k's -B (default 0x100000000)"
	@echo
	@echo "Packaging this archive (the original targets):"
	@echo "make archive  Construct the files: archive.tgz and archive.zip"
	@echo "make dosd     Put them in my D drive"
	@echo "make dose     Put them in my E drive"
	@echo "make pub      Put them also in my home page"
	@echo "make sshpubd  Put them in /dosd and my home page using scp"
	@echo "make sshpube  Put them in /dose and my home page using scp"
	@echo

# What the build needs from outside this tree
tools:
	@test -x $(CINTCODE)/bin/cintsys || { \
	  echo "No $(CINTCODE)/bin/cintsys: build the host Cintcode BCPL system"; \
	  echo "(make -C $(CINTCODE) bcplready), or set CINTCODE=..."; exit 1; }
	@test -f $(SBC3_BCPL)/cintcode/com/sial-68k.b || { \
	  echo "No $(SBC3_BCPL)/cintcode/com/sial-68k.b: set SBC3_BCPL to"; \
	  echo "mega-micros-sbc3/src/diskimages/src/bcpl"; exit 1; }
	@grep -q 'TRIPOS/S' $(SBC3_BCPL)/cintcode/com/sial-68k.b || { \
	  echo "sial-68k.b has no TRIPOS switch: apply $(P)/sbc3/sial-68k-tripos.patch"; \
	  echo "to the SBC3 repo"; exit 1; }
	@command -v python3 >/dev/null || { echo "Python 3 is needed"; exit 1; }
	@command -v vasmm68k_mot >/dev/null || command -v m68k-linux-gnu-as >/dev/null || { \
	  echo "An assembler is needed: vasmm68k_mot, or the GNU m68k binutils"; exit 1; }

# 1. Convert the TRIPOS sources and compile them with the 2019 front end
convert: $(W)/summary.txt
$(W)/summary.txt: | tools
$(W)/summary.txt: $(P)/build.sh $(P)/tripos2modern.py $(P)/skip.txt $(P)/cambridge.txt $(STUBS)
	$(P)/build.sh $(SRC) $(CINTCODE)
	@test -f $@

# 2. 68030 object files
objects: $(W)/tripos/summary.txt
$(W)/tripos/summary.txt: $(W)/summary.txt $(P)/objects.sh $(P)/tripobj.py | tools
	$(P)/objects.sh $(SBC3_BCPL) $(CINTCODE)
	@test -f $@

# 3. The kernel stages
stage1: $(W)/stage1/tripos1.srec
$(W)/stage1/tripos1.srec: $(W)/tripos/summary.txt $(P)/stage1.sh $(KERNEL)
	$(P)/stage1.sh $(CINTCODE)
	@test -f $@

stage2: $(W)/stage2/tripos2-cli.srec
$(W)/stage2/tripos2-cli.srec: $(W)/tripos/summary.txt $(P)/stage2.sh $(KERNEL)
	$(P)/stage2.sh $(CINTCODE)
	@test -f $@

stage3: $(W)/stage3/tripos3.srec
$(W)/stage3/tripos3.srec: $(W)/tripos/summary.txt $(P)/stage3.sh $(KERNEL) $(P)/disc/tripdisc.py
	$(P)/stage3.sh $(CINTCODE) $(DISC_BLOCKS)
	@test -f $@ && test -f $(W)/stage3/tripos-disc.img

clean:
	rm -rf $(W)

# ---------------------------------------------------------------------
# Packaging this archive (Martin Richards' targets; "all" is now
# "archive")

PUB = /homes/mr/public_html

# Public HTML directory if not mountable on this machine
# and the shared drive is called E: (/dose on Linux).
# Remember to call ssh-add before calling make sshpub.
SSHPUB = sandy.cl.cam.ac.uk:public_html

archive:
	rm -f *~ */*~
	echo >TGZDATE
	echo -n "Distributed from machine: " >>TGZDATE
	hostname >>TGZDATE
	date >>TGZDATE
	rm -f FILES
	cp doc/README .
	(cd ..; tar cvzf archive.tgz Archive)
	rm -f ../archive.zip
	(cd ..; zip -rv9 archive.zip Archive)
	cp TGZDATE FILES
	ls -l ../archive.tgz ../archive.zip>>FILES

pub:	dosd
	cp README FILES ../archive.tgz ../archive.zip $(PUB)/Archive
	cat FILES

sshpubd:	dosd
	scp README FILES ../archive.tgz ../archive.zip $(SSHPUB)/Archive
	cat FILES

sshpube:	dose
	scp README FILES ../archive.tgz ../archive.zip $(SSHPUB)/Archive
	cat FILES

dosd:	archive
	cp ../archive.tgz ../archive.zip /dosd

dose:	archive
	cp ../archive.tgz ../archive.zip /dose
