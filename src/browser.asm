; +3e BROWSER - finds the +3DOS partitions on the SD card, mounts them, and lists and launches
; the BASIC programs and .Z80 and .SNA snapshots on them.   Runs at 32768, called from BASIC with USR.

DOS_VERSION   equ $0103
DOS_OPEN      equ $0106
DOS_CLOSE     equ $0109
DOS_ABANDON   equ $010C
DOS_REF_HEAD  equ $010F
DOS_READ      equ $0112
DOS_WRITE     equ $0115
DOS_CATALOG   equ $011E
DOS_SET_DRIVE equ $012D
DOS_SET_MSG   equ $014E
IDE_DRIVE     equ $00A9
IDE_PART_NEW  equ $00B8
IDE_PART_INIT equ $00BB
IDE_PART_ERASE equ $00BE
IDE_PART_RENAME equ $00C1
IDE_PART_FIND equ $00B5
IDE_PART_READ equ $00C4
IDE_DOS_MAP   equ $00F1
IDE_DOS_UNMAP equ $00F4
IDE_DOS_MAPPING equ $00F7

RC_NOHANDLE   equ 60
RC_NOXDPB     equ 63

BANKM   equ $5B5C
FLAGS3  equ $5B66
LODDRV  equ $5B79
NEWPPC  equ $5C42
NSPPC   equ $5C44
VARS    equ $5C4B
DATADD  equ $5C57
E_LINE  equ $5C59
PROG    equ $5C53
CH_ADD  equ $5C5D

ROWS    equ 16              ; rows in a list
SMALLF  equ 32              ; files on the screen in the small font: two columns of ROWS
TOPROW  equ 4
MSGROW  equ 21

A_BACK  equ $07             ; white on black
A_TITLE equ $47             ; bright white on black
A_DRIVE equ $46             ; bright yellow
A_LIST  equ $45             ; bright cyan
A_BAR   equ $68             ; bright black on cyan
A_HELP  equ $44
A_MSG   equ $46

; drive table entry
D_UNIT  equ 0               ; 0/1 = SD card, 2/3 = floppy, 4 = RAM disk
D_PART  equ 1               ; partition number (2)
D_LET   equ 3               ; drive letter, 0 = not mounted
D_PREF  equ 4               ; letter it had last time
D_HIDE  equ 5               ; 1 = hidden from the lister
D_NAME  equ 6               ; 16 characters
D_SIZE  equ 22
MAXDRV  equ 64

; list entry: 11 name characters, size in K (255 = more), kind
K_AUTO  equ 0
K_PLAIN equ 1               ; BASIC saved without LINE
K_Z80   equ 2               ; this and above: snapshots
K_SNA   equ 3
E_SIZE  equ 13
MAXENT  equ 512

LIST    equ $A400           ; entry 0 is the catalogue's preload entry
DRIVES  equ $9E80
CFG     equ $9C80
CFGMAX  equ 29
MYSP    equ $BFDE

        org $8000
        jp start
mode:   db 0                ; 32771: 0 exit, 1 LOAD, 2 SPECTRUM, 3 USR 32793
fnlen:  db 0                ; 32772
fname:  ds 20               ; 32773
        jp runplain         ; 32793

;-------------------------------------------------------------------------------------------
start:  ld (basicsp),sp
        ld sp,MYSP
        exx
        push hl
        exx
        xor a
        ld (mode),a
        ld hl,0
        ld (notice),hl
        ld a,ROWS
        ld (mainwin),a
        ld hl,$FFFF          ; treat everything as held down until it is seen released
        ld (last),hl
        ld hl,0
        call dos             ; no "Retry, Ignore, Cancel" prompts: errors are reported here
        dw msg_off
        ld (oldalert),hl
        ld a,(LODDRV)
        call isdrv
        jr nc,bootok
        ld a,'A'
bootok: ld (bootdrv),a
        call setkeys
        call loadcfg
        call frame
rescan: ld hl,t_search
        call message
        call finddrives
        call applyhide
        call mountall
        xor a
        ld (cur),a
        call seekvis         ; first drive that is not hidden
newdrv: call readdrive
redraw: call frame
        call drawhead
        call setmain
        call drawlist
mainl:  call event
        ld a,e
        bit 0,a
        jp nz,drvscr
        bit 1,a
        jp nz,keyscr
        bit 2,a
        jr nz,rescan
        bit 3,a
        jp nz,quit
        bit 7,a
        jp nz,font
        ld a,d
        bit 4,a
        jp nz,launch
        bit 2,a
        jr nz,prevd
        bit 3,a
        jr nz,nextd
        call movesel
        jr mainl
nextd:  ld c,1
        jr chdrv
prevd:  ld c,$FF
chdrv:  call stepvis
        jr nc,mainl
        jr newdrv

isdrv:  cp 'A'               ; carry if A is not a drive letter
        ret c
        cp 'Q'
        ccf
        ret

quit:   xor a
leave:  ld (mode),a
        call waitup
        ld hl,(oldalert)
        ld a,h
        or l
        jr z,nomsg
        ld a,$FF
        call dos
        dw DOS_SET_MSG
nomsg:  ld a,A_BACK
        call clear
        pop hl               ; HL' as BASIC left it
        push hl
        exx
        pop hl
        exx
        ld sp,(basicsp)
        ld a,(mode)
        ld c,a
        ld b,0
        ret

msg_off: xor a
        jp DOS_SET_MSG

;--- calling +3DOS: CALL dos / DW routine -----------------------------------------------------
dos:    ex (sp),hl
        push af
        ld a,(hl)
        ld (dosjp+1),a
        inc hl
        ld a,(hl)
        ld (dosjp+2),a
        inc hl
        pop af
        ex (sp),hl
        push af
        push bc
        ld a,(BANKM)
        or 7
        res 4,a
        call setbank
        pop bc
        pop af
dosjp:  call 0
        push af
        push bc
        ld a,(BANKM)
        and $F8
        set 4,a
        call setbank
        pop bc
        pop af
        ret
setbank: di
        ld (BANKM),a
        ld bc,$7FFD
        out (c),a
        ei
        ret

; runs in the DOS memory map: copies the 8-byte header of file B out of page 7
gethead: call DOS_REF_HEAD
        ret nc
        push af
        push ix
        pop hl
        ld de,hdr
        ld bc,8
        ldir
        pop af
        ret

;--- finding drives ---------------------------------------------------------------------------
finddrives:
        xor a
        ld (ndrv),a
        ld (iside),a
        ld ix,DRIVES
        ld hl,maps
        ld de,maps+1
        ld bc,47
        ld (hl),$FF
        ldir
        call dos
        dw DOS_VERSION
        jp p,plain3          ; sign flag set = IDEDOS is there
        ld a,1
        ld (iside),a
        ld hl,maps           ; what is mounted already?
        ld e,'A'
fd1:    push hl
        push de
        push ix
        ld l,e
        ld bc,buf
        call dos
        dw IDE_DOS_MAPPING
        pop ix
        pop de
        pop hl
        jr nc,fd2
        jr z,fd2
        ld (hl),a
        inc hl
        ld (hl),c
        inc hl
        ld (hl),b
        inc hl
        jr fd3
fd2:    inc hl
        inc hl
        inc hl
fd3:    inc e
        ld a,e
        cp 'Q'
        jr nz,fd1
        xor a                ; partitions on each card
fd4:    ld (unit),a
        push ix
        call dos
        dw IDE_DRIVE
        pop ix
        jr nc,fd7
        ld bc,0
fd5:    push ix
        push bc
        ld a,(unit)
        ld hl,buf
        call dos
        dw IDE_PART_READ
        pop bc
        pop ix
        jr nc,fd7            ; past the last partition
        ld a,(buf+16)
        cp 3                 ; a +3DOS data partition
        call z,addpart
        inc bc
        ld a,b
        or c
        jr nz,fd5
fd7:    ld a,(unit)
        inc a
        cp 2
        jr nz,fd4
        ld hl,maps           ; then floppies and the RAM disk
        ld e,'A'
fd8:    ld a,(hl)
        inc hl
        inc hl
        inc hl
        cp 2
        jr c,fd10
        cp 5
        jr nc,fd10
        cp 3
        jr nz,fd9
        ld a,(FLAGS3)        ; bit 5: a second floppy drive is fitted
        bit 5,a
        ld a,3
        jr z,fd10
fd9:    call adddev
fd10:   inc e
        ld a,e
        cp 'Q'
        jr nz,fd8
        ret
plain3: ld a,(FLAGS3)        ; an ordinary +3: floppies and RAM disk only
        ld e,'A'
        bit 4,a
        ld a,2
        call nz,adddev
        ld a,(FLAGS3)
        inc e
        bit 5,a
        ld a,3
        call nz,adddev
        ld e,'M'
        ld a,4
adddev: push hl              ; add device A, mounted as drive E
        push de
        push af
        ld a,(ndrv)
        cp MAXDRV
        jr nc,ad2
        pop af
        push af
        ld (ix+D_UNIT),a
        ld (ix+D_LET),e
        ld (ix+D_PREF),e
        ld (ix+D_HIDE),0
        cp 4
        ld hl,t_ram
        jr z,ad1
        cp 3
        ld hl,t_flop2
        jr z,ad1
        ld hl,t_flop1
ad1:    call setname
ad2:    pop af
        pop de
        pop hl
        ret
setname: push ix             ; copy 16 characters from HL and move on to the next entry
        ex (sp),hl
        ld de,D_NAME
        add hl,de
        ex de,hl
        pop hl
        push bc
        ld bc,16
        ldir
        ld de,D_SIZE
        add ix,de
        pop bc
        ld a,(ndrv)
        inc a
        ld (ndrv),a
        ret
addpart: ld a,(ndrv)         ; add partition BC of (unit), described in buf
        cp MAXDRV-3
        ret nc
        ld a,(unit)
        ld (ix+D_UNIT),a
        ld (ix+D_PART),c
        ld (ix+D_PART+1),b
        ld (ix+D_HIDE),0
        ld hl,maps           ; mounted already?
        ld e,'A'
ap1:    ld a,(unit)
        cp (hl)
        inc hl
        jr nz,ap2
        ld a,(hl)
        cp c
        jr nz,ap2
        inc hl
        ld a,(hl)
        dec hl
        cp b
        jr z,ap3
ap2:    inc hl
        inc hl
        inc e
        ld a,e
        cp 'Q'
        jr nz,ap1
        ld e,0
ap3:    ld (ix+D_LET),e
        ld (ix+D_PREF),e
        ld hl,buf
        jr setname

getdrv: ld ix,DRIVES         ; IX = entry A
        or a
        ret z
        push bc
        push de
        ld b,a
        ld de,D_SIZE
gd1:    add ix,de
        djnz gd1
        pop de
        pop bc
        ret

;--- mounting -----------------------------------------------------------------------------------
mountall: xor a              ; mount all we can; the rest are mounted when they are selected
ma1:    ld hl,ndrv
        cp (hl)
        ret nc
        push af
        call getdrv
        ld a,(ix+D_HIDE)
        or a
        jr nz,ma2
        call mount1
        jr c,ma2
        call isfull
        jr nz,ma2            ; this one is bad: carry on with the others
        pop af
        ret
ma2:    pop af
        inc a
        jr ma1

isfull: cp RC_NOXDPB         ; Z if the ROM cannot have any more partitions mounted
        ret z
        cp RC_NOHANDLE
        ret

mount1: ld a,(ix+D_LET)      ; mount entry IX if it is not. Carry = success, else A = error
        or a
        scf
        ret nz
        call freelet
        ret nc
        push ix
        push af
        ld l,a
        ld a,(ix+D_UNIT)
        ld c,(ix+D_PART)
        ld b,(ix+D_PART+1)
        ld h,0
        call mapnow
        pop bc               ; B = letter
        pop ix
        ret nc
        ld (ix+D_LET),b
        ld (ix+D_PREF),b
        ret

; with bit 6 of FLAGS3 clear, so that the user's permanent drive letters are never changed
mapnow: call tempmap
        call dos
        dw IDE_DOS_MAP
        jr endmap
unmapnow: call tempmap
        call dos
        dw IDE_DOS_UNMAP
endmap: push af
        ld a,(oldfl3)
        ld (FLAGS3),a
        pop af
        ret
tempmap: push af
        ld a,(FLAGS3)
        ld (oldfl3),a
        res 6,a
        ld (FLAGS3),a
        pop af
        ret

freelet: ld a,(ix+D_PREF)    ; carry and A = a free drive letter for entry IX
        or a
        jr z,fl1
        ld c,1
        call letused
        ccf
        ret c
fl1:    ld c,0               ; first choice: a letter no other partition has had
fl2:    ld a,'C'
fl3:    push af
        call letused
        jr nc,fl4
        pop af
        inc a
        cp 'Q'
        jr nz,fl3
        inc c
        ld a,c
        cp 2
        jr nz,fl2
        ld a,RC_NOXDPB       ; nothing free: treat it like a full mapping table
        or a
        ret
fl4:    pop af
        scf
        ret
letused: push ix             ; carry if letter A is in use (C=0: or is another entry's old one)
        push bc
        push de
        ld e,a
        ld a,(ndrv)
        ld b,a
        ld a,e
        ld ix,DRIVES
        ld de,D_SIZE
        or a
        inc b
        jr lu3
lu1:    cp (ix+D_LET)
        jr z,lu4
        bit 0,c
        jr nz,lu2
        cp (ix+D_PREF)
        jr z,lu4
lu2:    add ix,de
lu3:    djnz lu1
        or a
        jr lu5
lu4:    scf
lu5:    pop de
        pop bc
        pop ix
        ret

mount:  call mount1          ; mount IX, unmounting another partition if there is no room
        ret c
        call isfull
        scf
        ccf
        ret nz
        ld (moerr),a
        ld hl,(ndrv)
        ld b,l
        ld iy,DRIVES         ; interrupts use IY, so they are off whenever it is borrowed
        di
mo1:    ld a,(iy+D_LET)
        or a
        jr z,mo2
        ld a,(iy+D_UNIT)
        cp 2
        jr nc,mo2
        ld a,(bootdrv)
        cp (iy+D_LET)
        jr z,mo2
        push bc
        push iy
        push ix
        ld l,(iy+D_LET)
        ld iy,$5C3A
        ei
        call unmapnow
        pop ix
        di
        pop iy
        jr nc,mo3
        ld (iy+D_LET),0
        push iy
        ld iy,$5C3A
        ei
        call mount1
        di
        pop iy
        jr nc,mo3
        pop bc
        ld iy,$5C3A
        ei
        ret
mo3:    pop bc
mo2:    ld de,D_SIZE
        add iy,de
        djnz mo1
        ld iy,$5C3A
        ei
        ld a,(moerr)
        or a
        ret

;--- choosing a drive ------------------------------------------------------------------------------
seekvis: ld a,(ndrv)         ; make (cur) a drive that is not hidden; (cur)=255 if there is none
        or a
        jr z,sv2
        ld b,a
sv1:    ld a,(cur)
        call getdrv
        ld a,(ix+D_HIDE)
        or a
        ret z
        ld c,1
        call bump
        djnz sv1
sv2:    ld a,$FF
        ld (cur),a
        ret
stepvis: ld a,(cur)          ; go C (+1/-1) drives on. Carry = moved
        cp $FF
        ret z
        ld (oldcur),a
        ld a,(ndrv)
        ld b,a
st1:    call bump
        ld a,(cur)
        call getdrv
        ld a,(ix+D_HIDE)
        or a
        jr z,st2
        djnz st1
st2:    ld a,(oldcur)
        ld hl,cur
        cp (hl)
        ret z
        scf
        ret
bump:   ld a,(ndrv)
        ld e,a
        ld a,(cur)
        add a,c
        cp $FF
        jr nz,bu1
        ld a,e
        dec a
bu1:    cp e
        jr c,bu2
        xor a
bu2:    ld (cur),a
        ret

;--- reading a directory -----------------------------------------------------------------------------
readdrive:
        ld hl,0
        ld (count),hl
        ld (sel),hl
        ld (top),hl
        ld hl,0
        ld (errtxt),hl
        ld a,(cur)
        cp $FF
        ret z
        call frame
        call drawhead
        ld hl,t_reading
        call message
        ld a,(cur)
        call getdrv
        call mount
        jr nc,rderr
        call drawhead        ; it has a letter now
        ld a,(cur)
        call getdrv
        ld a,(ix+D_LET)
        ld (wild),a
        ld hl,LIST
        ld b,E_SIZE
rd1:    ld (hl),0
        inc hl
        djnz rd1
        ld hl,LIST
        ld (ptr),hl
        ld hl,0
        ld (ncat),hl
rd2:    ld hl,(ncat)         ; catalogue in lumps of 32, each starting from the last name seen
        ld de,MAXENT-31
        or a
        sbc hl,de
        jr nc,rd4
        ld b,33
        ld c,0
        ld de,(ptr)
        ld hl,wild
        call dos
        dw DOS_CATALOG
        jr nc,rderr
        ld a,b
        or a
        jr z,rd4
        dec a                ; B counts the preloaded entry too
        jr z,rd4
        push af
        ld hl,(ncat)
        ld e,a
        ld d,0
        add hl,de
        ld (ncat),hl
        ld b,a
        ld hl,(ptr)
        ld de,E_SIZE
rd3:    add hl,de
        djnz rd3
        ld (ptr),hl
        pop af
        cp 32
        jr z,rd2
rd4:    jr filter
rderr:  ld hl,t_notready
        or a
        jr z,re1
        cp 22
        ld hl,t_nodrive
        jr z,re1
        cp 5
        ld hl,t_unform
        jr z,re1
        cp 6
        jr z,re1
        ld hl,t_diskerr+13
        call num3
        ld hl,t_diskerr
re1:    ld (errtxt),hl
        ret

; keep the BASIC programs and snapshots, squeezing out everything else
filter: ld hl,0
        ld (done),hl
        ld hl,LIST+E_SIZE
        ld (src),hl
        ld (dst),hl
fi1:    ld hl,(done)
        ld de,(ncat)
        or a
        sbc hl,de
        ret nc
        ld a,(done)
        and 7
        call z,progress
        ld hl,(src)          ; attributes live in the top bits of the name
        ld b,11
fi2:    res 7,(hl)
        inc hl
        djnz fi2
        ld hl,(src)
        call classify
        jr nc,fi4
        ld c,a
        ld hl,(src)
        ld de,(dst)
        push bc
        ld bc,11
        ldir
        pop bc
        ld a,(hl)
        inc hl
        inc (hl)
        dec (hl)
        jr z,fi3
        ld a,$FF
fi3:    ld (de),a
        inc de
        ld a,c
        ld (de),a
        inc de
        ld (dst),de
        ld hl,(count)
        inc hl
        ld (count),hl
fi4:    ld hl,(src)
        ld de,E_SIZE
        add hl,de
        ld (src),hl
        ld hl,(done)
        inc hl
        ld (done),hl
        jr fi1

progress: ld hl,(done)
        ld de,t_prog+10
        call num3w
        ld hl,(ncat)
        ld de,t_prog+17
        call num3w
        ld hl,t_prog
        jp message

; what is the file in entry HL?  Carry and A = kind, or no carry if it is not for us
classify: push hl
        call makename
        pop hl
        ld de,8
        add hl,de
        ld de,x_z80
        ld c,K_Z80
        call isext
        ret c
        ld de,x_sna
        ld c,K_SNA
        call isext
        ret c
cl1:    ld hl,fname
        ld bc,$0101          ; file 1, exclusive read
        ld de,$0001          ; must exist; read its header
        call dos
        dw DOS_OPEN
        ret nc
        ld b,1
        call dos
        dw gethead
        push af
        ld b,1
        call dos
        dw DOS_CLOSE
        pop af
        jr nc,cl3
        jr z,cl3             ; no header
        ld a,(hdr)
        or a
        jr nz,cl3            ; type 0 = program
        ld a,(hdr+4)         ; autostart line; 32768 or more = none
        cp $40
        ld a,K_AUTO
        jr c,cl2
        ld a,K_PLAIN
cl2:    scf
        ret
cl3:    or a
        ret

; carry and A = C if the extension at HL is the one at DE
isext:  push hl
        ld b,3
ie1:    ld a,(de)
        cp (hl)
        jr nz,ie2
        inc hl
        inc de
        djnz ie1
        pop hl
        ld a,c
        scf
        ret
ie2:    pop hl
        or a
        ret

; fname = "C:NAME.EXT",$FF for entry HL; fnlen = its length
makename: ld de,fname
        ld a,(wild)
        ld (de),a
        inc de
        ld a,':'
        ld (de),a
        inc de
        ld b,8
        push hl
        call mn2
        pop hl
        ld bc,8
        add hl,bc
        ld a,(hl)
        cp ' '
        jr z,mn1
        ld a,'.'
        ld (de),a
        inc de
        ld b,3
        call mn2
mn1:    ld a,$FF
        ld (de),a
        ld hl,$10000-fname
        add hl,de
        ld a,l
        ld (fnlen),a
        ret
mn2:    ld a,(hl)
        cp ' '
        ret z
        ld (de),a
        inc de
        inc hl
        djnz mn2
        ret

;--- launching -----------------------------------------------------------------------------------------
launch: ld hl,(count)
        ld a,h
        or l
        jp z,mainl
        ld hl,(sel)
        call entry
        push hl
        call makename
        pop hl
        ld de,12
        add hl,de
        ld a,(hl)
        cp K_Z80
        jr c,la2
        ld a,(iside)
        or a
        ld hl,t_need3e
        jr z,la1
        ld a,(cur)
        call getdrv
        ld a,(ix+D_UNIT)
        cp 2
        ld a,2
        jr c,la3
        ld hl,t_needsd
la1:    call message
        jp mainl
la2:    cp K_PLAIN
        ld a,1
        jr nz,la3
        ld a,3
la3:    push af
        ld hl,t_loading
        call message
        ld a,(wild)          ; so that the program finds its other files
        ld (LODDRV),a
        call dos
        dw DOS_SET_DRIVE
        pop af
        jp leave

; USR 32793 from the BASIC loader: RUN a program that was saved without LINE.  LOAD would only stop
; with "0 OK", so this puts the program in memory the way the ROM does and starts its first line.
; It works from the screen because the program may cover everything else.
PSTUB   equ $5000
runplain: ld hl,$5A00          ; hide the working area
        ld de,$5A01
        ld bc,255
        ld (hl),0
        ldir
        ld hl,stub
        ld de,PSTUB
        ld bc,stubend-stub
        ldir
        ld hl,fname
        ld de,PSTUB+pname-stub
        ld bc,20
        ldir
        jp PSTUB

stub:   exx
        push hl
        exx
        ld hl,0
        add hl,sp
        ld (PSTUB+psp-stub),hl
        ld sp,$57FE
        ld hl,PSTUB+pname-stub
        ld bc,$0101
        ld de,$0001
        ld ix,DOS_OPEN
        call PSTUB+pdos-stub
        jr nc,pfail
        ld b,1
        ld ix,PSTUB+phead-stub
        call PSTUB+pdos-stub
        ld sp,(PSTUB+psp-stub)
        ld hl,(E_LINE)       ; delete the loader and its variables
        dec hl
        ld de,(PROG)
        call $19E5           ; RECLAIM-1
        ld hl,(PROG)
        ld bc,(PSTUB+phdr-stub+1)
        call $1655           ; MAKE-ROOM ("Out of memory" if there is none)
        ld hl,(PROG)
        ld de,(PSTUB+phdr-stub+5)
        add hl,de
        ld (VARS),hl
        ld hl,(PROG)
        push hl
        dec hl
        ld (DATADD),hl
        pop hl
        ld sp,$57FE
        ld bc,$0100          ; file 1, page 0 at $C000
        ld de,(PSTUB+phdr-stub+1)
        ld ix,DOS_READ
        call PSTUB+pdos-stub
        ld b,1
        ld ix,DOS_CLOSE
        call PSTUB+pdos-stub
        ld hl,0
        ld (NEWPPC),hl
        xor a
        ld (NSPPC),a
pfail:  ld hl,PSTUB+pcr-stub ; BASIC is still reading the line that has just been deleted
        ld (CH_ADD),hl
        ld sp,(PSTUB+psp-stub)
        exx
        pop hl
        exx
        ld bc,0
        ret
pdos:   ld (PSTUB+pjp-stub+1),ix
        push bc
        ld a,(BANKM)
        or 7
        res 4,a
        call PSTUB+pbank-stub
        pop bc
pjp:    call 0
        push af
        push bc
        ld a,(BANKM)
        and $F8
        set 4,a
        call PSTUB+pbank-stub
        pop bc
        pop af
        ret
pbank:  di
        ld (BANKM),a
        ld bc,$7FFD
        out (c),a
        ei
        ret
phead:  call DOS_REF_HEAD
        push ix
        pop hl
        ld de,PSTUB+phdr-stub
        ld bc,8
        ldir
        ret
psp:    dw 0
pcr:    db 13,13
phdr:   ds 8
pname:  ds 20
stubend:

;--- the two lists: files, and drives --------------------------------------------------------------------
setmain: ld hl,filerow
        ld (rowfn),hl
        ld a,(mainwin)
        ld (window),a
        ret

font:   ld a,(mainwin)       ; F: the other font, with the same file selected
        xor ROWS+SMALLF
        ld (mainwin),a
        ld c,a
        ld hl,(sel)
        ld a,l
        and $F0
        ld l,a
        bit 5,c
        jr z,fo1
        ld de,ROWS
        or a
        sbc hl,de
        jr nc,fo1
        ld hl,0
fo1:    ld (top),hl
        call setmain
        call drawlist
        call savecfg
        ld hl,t_blank
        call message
        ld hl,(count)
        ld a,h
        or l
        call z,empty
        jp mainl

entry:  inc hl               ; HL = address of list entry HL
        ld d,h
        ld e,l
        add hl,hl
        add hl,de
        add hl,hl
        add hl,hl
        add hl,de            ; x 13
        ld de,LIST
        add hl,de
        ret

movesel: rrca                ; bit 0 up, bit 1 down
        jr c,msup
        rrca
        ret nc
        ld hl,(sel)
        inc hl
        ld de,(count)
        push hl
        or a
        sbc hl,de
        pop hl
        ret nc
        jr msgo
msup:   ld hl,(sel)
        ld a,h
        or l
        ret z
        dec hl
msgo:   push hl
        ld c,A_LIST
        call bar             ; bar off
        pop hl
        ld (sel),hl
        ld de,(top)          ; scroll half a page when it leaves the window
        or a
        sbc hl,de
        jr c,msup2
        ld a,h
        or a
        jr nz,msdn2
        ld a,(window)
        dec a
        cp l
        jr nc,msbar
msdn2:  call halfwin
        ld hl,(top)
        add hl,de
        jr mstop
msup2:  call halfwin
        ld hl,(top)
        or a
        sbc hl,de
        jr nc,mstop
        ld hl,0
mstop:  ld (top),hl
        jr drawlist
msbar:  ld c,A_BAR
bar:    ld hl,(sel)          ; colour the selected row with C
        ld de,(top)
        or a
        sbc hl,de
        ld a,(window)
        cp SMALLF
        ld a,l
        jr z,bar6
        add a,TOPROW
        ld b,1
        jp rowattr
bar6:   and 15               ; half a row
        add a,TOPROW
        ld h,0
        ld e,l
        ld l,a
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,e
        and 16
        or l
        ld l,a
        ld de,$5800
        add hl,de
        ld b,16
ba1:    ld (hl),c
        inc hl
        djnz ba1
        ret
halfwin: ld a,(window)       ; DE = half of what the window shows
        rrca
        ld e,a
        ld d,0
        ret

drawlist: ld hl,(count)
        ld a,h
        or l
        jr z,empty
        ld a,TOPROW
        ld b,ROWS
        ld c,A_LIST
        call rowattr
        ld hl,(top)
        ld b,0
dl1:    push bc
        push hl
        ld a,(window)
        cp SMALLF
        jr z,dl4
        ld a,b
        add a,TOPROW
        ld d,a
        ld e,0
        ld (at),de
        ld de,(count)
        or a
        sbc hl,de
        jr nc,dl2
        add hl,de
        call rowjp
        jr dl3
dl2:    call blankrow
dl3:    pop hl
        inc hl
        pop bc
        inc b
        ld a,(window)
        cp b
        jr nz,dl1
        jp msbar
dl4:    call smallrow
        jr dl3
rowjp:  push hl
        ld hl,(rowfn)
        ex (sp),hl
        ret

empty:  ld hl,(errtxt)
        ld a,h
        or l
        jr nz,em1
        ld hl,t_none
        ld a,(cur)
        cp $FF
        jr nz,em1
        ld hl,t_allhid
em1:    jp message

filerow: call entry          ; "  NAME    .EXT    BASIC    12K"
        call space
        ld b,8
        call putn
        ld a,(hl)
        cp ' '
        ld a,'.'
        jr nz,fr1
        ld a,' '
fr1:    call putc
        ld b,3
        call putn
        push hl
        ld b,4
        call spaces
        inc hl
        ld a,(hl)
        ld hl,t_kbas
        cp K_Z80
        jr c,fr2
        ld hl,t_kz80
        jr z,fr2
        ld hl,t_ksna
fr2:    call puts
        pop hl
        ld a,(hl)
        ld hl,t_size
        push af
        call num3
        ld hl,t_size
        call puts
        pop af
        inc a
        ld a,' '
        jr nz,fr3
        ld a,'+'
fr3:    call putc
        ld b,3
        jp spaces

; file HL in place B (0-31) of the window, in the small font: " NAME    .EXT  12K"
smallrow: ld a,b
        and 15
        add a,TOPROW
        ld c,a
        and $18
        or $40
        ld d,a
        ld a,c
        and 7
        rrca
        rrca
        rrca
        ld e,a
        ld a,b
        and 16
        or e
        ld e,a
        ld (at6),de
        ex de,hl
        ld c,8
sr1:    push hl
        ld b,16
sr2:    ld (hl),0
        inc l
        djnz sr2
        pop hl
        inc h
        dec c
        jr nz,sr1
        ex de,hl
        ld de,(count)
        or a
        sbc hl,de
        ret nc
        add hl,de
        call entry
        ld a,6
        ld (x6),a
        ld b,8
        call putn6
        ld a,(hl)
        cp ' '
        ld a,'.'
        jr nz,sr3
        ld a,' '
sr3:    call putc6
        ld b,3
        call putn6
        ld a,(hl)
        push af
        ld hl,t_size
        call num3
        ld a,90
        ld (x6),a
        ld hl,t_size
        ld b,4
        call putn6
        pop af
        inc a
        ret nz
        ld a,'+'
        jr putc6
putn6:  ld a,(hl)
        inc hl
        call putc6
        djnz putn6
        ret

; one character (x6) pixels right of (at6), which has been cleared.  Lower case is shown as capitals.
putc6:  push hl
        push de
        push bc
        cp 96
        jr c,p61
        sub 32
p61:    sub 32
        jr z,p66
        jr nc,p62
        ld a,'?'-32
p62:    ld l,a               ; x 6
        ld e,a
        ld h,0
        ld d,h
        add hl,hl
        add hl,de
        add hl,hl
        ld de,font6
        add hl,de
        ex de,hl
        ld a,(x6)
        ld c,a
        rrca
        rrca
        rrca
        and 31
        ld hl,(at6)
        add a,l
        ld l,a
        ld b,6
        ld a,c               ; the four places a character can have in its bytes
        and 6
        jr z,q0
        cp 4
        jr c,q2
        jr z,q4
q6:     inc h
        ld a,(de)
        inc de
        rlca
        rlca
        ld c,a
        and $03
        or (hl)
        ld (hl),a
        inc l
        ld a,c
        and $FC
        ld (hl),a
        dec l
        djnz q6
        jr p66
q4:     inc h
        ld a,(de)
        inc de
        rrca
        rrca
        rrca
        rrca
        ld c,a
        and $0F
        or (hl)
        ld (hl),a
        inc l
        ld a,c
        and $F0
        ld (hl),a
        dec l
        djnz q4
        jr p66
q2:     inc h
        ld a,(de)
        inc de
        rrca
        rrca
        or (hl)
        ld (hl),a
        djnz q2
        jr p66
q0:     inc h
        ld a,(de)
        inc de
        ld (hl),a
        djnz q0
p66:    ld hl,x6
        ld a,(hl)
        add a,6
        ld (hl),a
        pop bc
        pop de
        pop hl
        ret

drvrow: ld a,l               ; "  C: PARTITION NAME    SHOWN"
        call getdrv
        call space
        ld a,(ix+D_LET)
        or a
        jr nz,dr1
        ld a,'-'
dr1:    call putc
        ld a,':'
        call putc
        call space
        push ix
        pop hl
        ld de,D_NAME
        add hl,de
        ld b,16
        call putn
        call space
        ld hl,t_hidden
        ld a,(ix+D_HIDE)
        or a
        jr nz,dr2
        ld hl,t_notmnt
        ld a,(ix+D_LET)
        or a
        jr z,dr2
        ld hl,t_shown
dr2:    call puts
        jp space

;--- the drives screen --------------------------------------------------------------------------------------
drvscr: ld hl,0
        ld (sel),hl
        ld (top),hl
drvagn: call frame           ; back here after a job, with the same drive selected
        ld de,$0200
        ld hl,t_drvhead
        call putsat
        ld de,$1600
        ld hl,t_dhelp1
        call putsat
        ld de,$1700
        ld hl,t_dhelp2
        call putsat
        ld a,(ndrv)
        ld l,a
        ld h,0
        ld (count),hl
        ld hl,sel            ; the list may be shorter now
        cp (hl)
        jr z,dv1
        jr nc,dv2
dv1:    dec a
        ld (hl),a
dv2:    ld a,(hl)
        ld hl,top
        cp (hl)
        jr nc,dv3
        ld (hl),a
dv3:    ld a,ROWS
        ld (window),a
        ld hl,drvrow
        ld (rowfn),hl
        xor a
        ld (changed),a
        call drawlist
        ld hl,(notice)       ; how the last job went
        ld a,h
        or l
        call nz,message
        ld hl,0
        ld (notice),hl
ds1:    call event
        ld a,e
        bit 5,a
        jp nz,newpart
        bit 6,a
        jp nz,delpart
        bit 7,a
        jp nz,fmtpart
        bit 2,a
        jp nz,renpart
        and $09              ; D or X goes back
        jr nz,ds3
        ld a,d
        and $0C              ; so does left or right
        jr nz,ds3
        bit 4,e              ; H or fire hides or shows the drive
        jr nz,ds2
        bit 4,d
        jr nz,ds2
        ld a,d
        call movesel
        jr ds1
ds2:    ld a,(sel)
        call getdrv
        ld a,(ix+D_HIDE)
        xor 1
        ld (ix+D_HIDE),a
        ld a,1
        ld (changed),a
        call drawlist
        jr ds1
ds3:    ld a,(changed)
        or a
        call nz,savecfg
        ld a,(cur)
        cp $FF
        jr nz,ds4
        xor a
        ld (cur),a
ds4:    call seekvis
        jp newdrv

;--- creating, deleting and formatting partitions ------------------------------------------------
newpart: call keephide
        ld a,(iside)
        or a
        ld hl,t_pneed
        jp z,pnote
        xor a                ; which cards are there?
        call hascard
        ld b,0
        jr nc,np1
        inc b
np1:    push bc
        ld a,1
        call hascard
        pop bc
        jr nc,np2
        set 1,b
np2:    ld a,b
        or a
        ld hl,t_nocard
        jp z,pnote
        dec a                ; 1, 2 or 3 -> card 0, card 1 or ask
        cp 2
        jr c,np4
        ld hl,t_which
        call message
        call getchar
        sub '1'
        cp 2
        jp nc,pcancel
np4:    ld (unit),a
        ld bc,0              ; it must have been set up with FORMAT TO
        ld hl,buf
        call dos
        dw IDE_PART_READ
        ld hl,t_unset
        jp nc,pnote
        ld hl,t_pname
        ld a,16
        call getline
        jp nc,pcancel
        ld a,(linelen)
        or a
        jp z,pcancel
        ld hl,linebuf
        ld de,pname16
        ld bc,16
        ldir
        ld hl,t_psize
np5:    ld a,2
        call getline
        jp nc,pcancel
        ld a,(linelen)
        or a
        ld a,16              ; just ENTER: the largest
        jr z,np7
        ld hl,linebuf
        call digit
        ld b,a
        ld a,(hl)
        cp ' '
        ld a,b
        jr z,np6
        add a,a
        add a,a
        add a,b
        add a,a
        ld b,a
        call digit
        add a,b
np6:    ld hl,t_psize2
        or a
        jr z,np5
        cp 17
        jr nc,np5
np7:    call mkentry
        ld hl,t_making
        call message
        ld a,(unit)
        ld hl,buf
        call dos
        dw IDE_PART_NEW
        jp nc,perror
        push bc
        ld a,(unit)
        call blankdir
        pop bc
        jr c,np8
        push af              ; a partition with no directory is no use: take it away again
        ld a,(unit)
        call dos
        dw IDE_PART_ERASE
        pop af
        jp perror
np8:    ld hl,t_made
        jp relist

digit:  ld a,(hl)
        inc hl
        sub '0'
        ret

hascard: push ix
        call dos
        dw IDE_DRIVE
        pop ix
        ret

; empty directory on card A, partition BC: 512 entries of $E5
blankdir: push ix
        ld l,$E5
        ld ix,31
        call dos
        dw IDE_PART_INIT
        pop ix
        ret

; partition entry in buf for A megabytes, the same as the ROM's NEW DATA makes
mkentry: ld c,a
        push bc
        ld hl,buf
        ld de,buf+1
        ld bc,63
        ld (hl),0
        ldir
        ld hl,pname16
        ld de,buf
        ld bc,16
        ldir
        ld hl,t_xdpb
        ld de,buf+32
        ld bc,23
        ldir
        pop bc
        ld a,3               ; +3DOS data
        ld (buf+16),a
        ld a,$FF             ; last sector = megabytes x 2048 - 1
        ld (buf+23),a
        ld a,c
        add a,a
        add a,a
        add a,a
        dec a
        ld (buf+24),a
        ld a,c               ; 16 "tracks" a megabyte, at most 255
        add a,a
        add a,a
        add a,a
        add a,a
        jr nz,me1
        dec a
me1:    ld (buf+50),a
        ld a,c
        cp 5
        jr nc,me2
        add a,a              ; up to 4MB: 2K blocks, as in the template
        dec a
        ld (buf+38),a
        ret
me2:    cp 9
        jr nc,me3
        dec a                ; up to 8MB: 4K blocks
        ld (buf+38),a
        ld hl,$1F05
        ld de,$F001
        jr me5
me3:    dec a                ; up to 16MB: 8K blocks
        srl a
        ld (buf+38),a
        bit 0,c
        ld a,$7F
        jr nz,me4
        ld a,c
        cp 16
        ld a,$FF
        jr nz,me4
        ld a,$F7
me4:    ld (buf+37),a
        ld hl,$3F06
        ld de,$C003
me5:    ld (buf+34),hl
        ld a,e
        ld (buf+36),a
        ld a,d
        ld (buf+41),a
        ret
;       SPT    BSH BLM EXM DSM    DRM    AL     CKS      OFF PSH PHM side tracks sectors
t_xdpb: db 0,2,4,$0F,0,$FF,0,$FF,1,$FF,0,0,$80,0,0,2,3,0,0,$80,0,0,2

delpart: ld hl,t_delete
        call askpart
        jp nc,drvagn
        push ix
        call letgo
        pop ix
        jp nc,perror
        ld a,(ix+D_UNIT)
        ld c,(ix+D_PART)
        ld b,(ix+D_PART+1)
        push ix
        call dos
        dw IDE_PART_ERASE
        pop ix
        jp nc,perror
        ld a,(ix+D_HIDE)     ; do not hide the next one to get this name
        or a
        ld hl,t_deleted
        jr z,relist
        call relist1
        call savecfg
        jp drvagn

relist: call relist1         ; the drives have changed: find them again
        jp drvagn
relist1: ld (notice),hl
        call finddrives
        call applyhide
        call mountall
        xor a
        ld (cur),a
        ret

fmtpart: ld hl,t_format
        call askpart
        jp nc,drvagn
        push ix
        call letgo
        pop ix
        jp nc,perror
        ld a,(ix+D_UNIT)
        ld c,(ix+D_PART)
        ld b,(ix+D_PART+1)
        call blankdir
        push af
        ld a,(ix+D_PREF)     ; put it back on the letter it had
        or a
        call nz,mount1
        pop af
        jp nc,perror
        ld hl,t_formed
        jp pnote

renpart: call keephide
        ld a,(sel)
        call getdrv
        ld a,(ix+D_UNIT)
        cp 2
        ld hl,t_notpart
        jp nc,pnote
        ld de,$1400
        ld hl,t_rename
        call putsat
        push ix
        pop hl
        ld de,D_NAME
        add hl,de
        ld b,16
        call putn
        ld hl,t_newname
        ld a,16
        call getline
        jp nc,pcancel
        ld a,(linelen)
        or a
        jp z,pcancel
        push ix              ; has another partition got this name?
        ld a,(ix+D_UNIT)
        ld hl,linebuf
        call dos
        dw IDE_PART_FIND
        pop ix
        jr nc,rn1
        ld a,c               ; finding itself is fine: only the capitals are changing
        cp (ix+D_PART)
        ld a,57
        jp nz,perror
        ld a,b
        cp (ix+D_PART+1)
        ld a,57
        jp nz,perror
        ld hl,linebuf        ; the ROM refuses that, so go by way of a name that cannot be typed
        ld de,buf+1
        ld bc,15
        ldir
        ld hl,buf
        ld (hl),'~'
        call setpart
        jp nc,perror
rn1:    ld hl,linebuf
        call setpart
        jp nc,perror
        push ix
        pop hl
        ld de,D_NAME
        add hl,de
        ex de,hl
        ld hl,linebuf
        ld bc,16
        ldir
        ld a,(ix+D_HIDE)     ; hidden drives are remembered by name
        or a
        call nz,savecfg
        ld hl,t_renamed
        jp pnote

setpart: push ix             ; give partition IX the name at HL
        ld a,(ix+D_UNIT)
        ld c,(ix+D_PART)
        ld b,(ix+D_PART+1)
        call dos
        dw IDE_PART_RENAME
        pop ix
        ret

; unmount entry IX, if it is mounted.  Carry = done
letgo:  ld a,(ix+D_LET)
        or a
        scf
        ret z
        push ix
        ld l,a
        call unmapnow
        pop ix
        ret nc
        ld (ix+D_LET),0
        ret

; is the selected drive a partition that may be wiped, and is the user sure?  HL = what is to be done
askpart: push hl
        call keephide
        ld a,(sel)
        call getdrv
        pop hl
        ld de,t_notpart
        ld a,(ix+D_UNIT)
        cp 2
        jr nc,ak1
        ld de,t_inuse
        ld a,(bootdrv)
        cp (ix+D_LET)
        jr z,ak1
        ld de,$1400
        call putsat
        push ix
        pop hl
        ld de,D_NAME
        add hl,de
        ld b,16
        call putn
        ld hl,t_sure
        call message
        push ix
        call getchar
        pop ix
        and $DF
        cp 'Y'
        scf
        ret z
        ld de,t_cancel
ak1:    ld (notice),de
        or a
        ret

keephide: ld a,(changed)     ; save what has been hidden before the list is rebuilt
        or a
        ret z
        xor a
        ld (changed),a
        jp savecfg

perror: ld hl,t_exists
        cp 57
        jr z,pnote
        ld hl,t_noroom
        cp 26
        jr z,pnote
        ld hl,t_perr+12
        call num3
        ld hl,t_perr
        jr pnote
pcancel: ld hl,t_cancel
pnote:  ld (notice),hl
        jp drvagn

;--- typing -------------------------------------------------------------------------------------------
; prompt HL, up to A characters in linebuf, padded with spaces.  Carry = ENTER, no carry = cancelled
getline: ld (linemax),a
        push hl
        ld hl,linebuf
        ld b,17
gl0:    ld (hl),' '
        inc hl
        djnz gl0
        ld (hl),0
        xor a
        ld (linelen),a
        pop hl
        call message
        ld hl,(at)
        ld (linepos),hl
gl1:    ld a,'_'
        call putend
        ld de,(linepos)
        ld hl,linebuf
        call putsat
        call getchar
        ld c,a
        ld a,' '
        call putend
        ld a,c
        cp 13
        scf
        ret z
        cp 27
        jr z,gl9
        cp 8
        jr nz,gl2
        ld a,(linelen)
        or a
        jr z,gl1
        dec a
        ld (linelen),a
        jr gl1
gl2:    ld hl,linemax
        ld a,(linelen)
        cp (hl)
        jr nc,gl1
        ld b,a
        ld a,(hl)
        cp 2                 ; the size: digits only
        ld a,c
        jr nz,gl3
        cp '0'
        jr c,gl1
        cp '9'+1
        jr nc,gl1
gl3:    cp ' '               ; no space at the start
        jr nz,gl4
        ld a,b
        or a
        jr z,gl1
        ld a,c
gl4:    call putend
        ld hl,linelen
        inc (hl)
        jr gl1
gl9:    or a
        ret
putend: push af
        ld a,(linelen)
        ld e,a
        ld d,0
        ld hl,linebuf
        add hl,de
        pop af
        ld (hl),a
        ret

; wait for a new key: A = character, 13 ENTER, 8 DELETE, 27 BREAK or EDIT
getchar: halt
        call scanchar
        jr c,getchar
gc1:    halt
        call scanchar
        jr nc,gc1
        ld e,a
        ld a,$FE
        call row
        rrca                 ; carry = CAPS SHIFT
        ld a,e
        jr c,gc3
        cp 30
        ld a,13
        ret z
        ld a,e
        cp 35
        ld a,' '
        ret z
        ld a,e
        call keychar
        cp 'A'
        ret c
        or $20
        ret
gc3:    cp 35
        jr z,gc4
        cp 15
        jr z,gc4
        cp 20
        ld a,8
        ret z
        ld a,e
keychar: ld e,a
        ld d,0
        ld hl,t_keys
        add hl,de
        ld a,(hl)
        ret
gc4:    ld a,27
        ret

scanchar: ld hl,$FE1E        ; like scankey, but CAPS and SYMBOL SHIFT do not count
        ld d,0
sh1:    ld a,h
        call row
        and l
        jr nz,sh3
        ld a,d
        add a,5
        ld d,a
        ld l,$1F
        cp 35
        jr nz,sh2
        ld l,$1D
sh2:    rlc h
        cp 40
        jr nz,sh1
        or a
        ret
sh3:    rrca
        jr c,sh4
        inc d
        jr sh3
sh4:    ld a,d
        scf
        ret

;--- choosing keys ---------------------------------------------------------------------------------------------
keyscr: call frame
        ld de,$0200
        ld hl,t_keyhead
        call putsat
        ld hl,newkeys
        ld b,5
ks0:    ld (hl),$FF
        inc hl
        djnz ks0
        ld c,0
ks1:    ld a,c               ; prompt
        add a,a
        add a,6
        ld d,a
        ld e,4
        ld (at),de
        ld hl,t_acts
        ld a,c
        add a,a
        ld e,a
        add a,a
        add a,a
        add a,e              ; x 10
        ld e,a
        ld d,0
        add hl,de
        call puts
        ld hl,t_press
        call message
ks2:    push bc
        call waitup
ks3:    halt
        call scankey
        jr nc,ks3
        pop bc
        call keyok
        jr c,ks4
        ld hl,t_taken
        call message
        jr ks2
ks4:    ld hl,newkeys
        ld b,0
        add hl,bc
        ld (hl),a
        push bc
        ld b,a
        ld a,c
        add a,a
        add a,6
        ld d,a
        ld e,14
        ld (at),de
        ld a,b
        call putkey
        pop bc
        inc c
        ld a,c
        cp 5
        jr nz,ks1
        ld hl,newkeys
        ld de,keys
        ld bc,5
        ldir
        call setkeys
        call waitup
        call savecfg
        ld hl,$FFFF
        ld (last),hl
        jp redraw

scankey: ld de,$0000         ; D = row*5: carry and A = the one key held down
        ld hl,$FEFE
sk1:    ld b,h
        ld c,l
        in a,(c)
        cpl
        and $1F
        jr nz,sk3
        ld a,d
        add a,5
        ld d,a
        rlc h
        ld a,d
        cp 40
        jr nz,sk1
        or a
        ret
sk3:    rrca
        jr c,sk4
        inc d
        jr sk3
sk4:    ld a,d
        scf
        ret

keyok:  ld e,a               ; carry if key A may be used for action C
        ld hl,t_resv
kk1:    ld a,(hl)
        inc hl
        cp $FF
        jr z,kk2
        cp e
        jr nz,kk1
        or a
        ret
kk2:    ld hl,newkeys
        ld b,5
kk3:    ld a,(hl)
        cp e
        jr z,kk4
        inc hl
        djnz kk3
        ld a,e
        scf
        ret
kk4:    ld a,e
        or a
        ret

putkey: ld e,a               ; print the name of key A
        cp 35
        ld hl,t_space
        jp z,puts
        cp 36
        ld hl,t_symbol
        jp z,puts
        ld hl,t_keys
        ld d,0
        add hl,de
        ld a,(hl)
        jp putc

;--- keyboard and joysticks ---------------------------------------------------------------------------------------
setkeys: ld hl,keys          ; turn 5 key numbers into port and mask pairs
        ld de,keytab
        ld b,5
se1:    push bc
        ld a,(hl)
        ld c,$FE
se2:    cp 5
        jr c,se3
        sub 5
        rlc c
        jr se2
se3:    ld b,a
        inc b
        ld a,$80
se4:    rlca
        djnz se4
        ex de,hl
        ld (hl),c
        inc hl
        ld (hl),a
        inc hl
        ex de,hl
        inc hl
        pop bc
        djnz se1
        ret

row:    ld b,a               ; A = keys held in half-row A
        ld c,$FE
        in a,(c)
        cpl
        and $1F
        ret

; D = up 1, down 2, left 4, right 8, fire 16      E = D 1, K 2, R 4, X 8, H 16, N 32, E 64, F 128
readkeys: ld de,0
        ld hl,keytab
        ld b,5
        ld c,1
rk1:    push bc
        ld a,(hl)
        inc hl
        call row
        and (hl)
        inc hl
        pop bc
        jr z,rk2
        ld a,d
        or c
        ld d,a
rk2:    sla c
        djnz rk1
        ld a,$BF
        call row
        bit 0,a              ; ENTER
        jr z,rk3
        set 4,d
rk3:    bit 2,a              ; K
        jr z,rk4
        set 1,e
rk4:    bit 4,a              ; H
        jr z,rk5
        set 4,e
rk5:    ld a,$FD
        call row
        bit 2,a              ; D
        jr z,rk5f
        set 0,e
rk5f:   bit 3,a              ; F
        jr z,rk6
        set 7,e
rk6:    ld a,$FB
        call row
        bit 2,a              ; E
        jr z,rk6r
        set 6,e
rk6r:   bit 3,a              ; R
        jr z,rk7n
        set 2,e
rk7n:   ld a,$7F
        call row
        bit 3,a              ; N
        jr z,rk7
        set 5,e
rk7:    ld a,$FE
        call row
        bit 2,a              ; X
        jr z,rk8
        set 3,e
rk8:    rrca                 ; CAPS SHIFT: the cursor keys, not a joystick
        ld a,$F7
        jr c,cursor
        call row             ; joystick in port 1: 1 left, 2 right, 3 down, 4 up, 5 fire
        ld hl,joy1
        call joy
        ld a,$EF             ; port 2: 6 left, 7 right, 8 down, 9 up, 0 fire
        call row
        ld hl,joy2
joy:    ld b,5
jo1:    rrca
        jr nc,jo2
        ld c,a
        ld a,d
        or (hl)
        ld d,a
        ld a,c
jo2:    inc hl
        djnz jo1
        ret
cursor: call row
        bit 4,a              ; 5 left
        jr z,cu1
        set 2,d
cu1:    ld a,$EF
        call row
        ld hl,curs
        jr joy
joy1:   db 4,8,2,1,16
joy2:   db 16,1,2,8,4
curs:   db 0,0,8,1,2         ; 0, 9, 8 right, 7 up, 6 down

; wait for something new: D = actions, E = commands.  Up and down repeat.
event:  halt
        call readkeys
        ld hl,(last)
        ld a,h
        cp d
        jr nz,ev1
        ld a,l
        cp e
        jr nz,ev1
        ld a,d
        and 3
        jr z,event
        ld hl,rept
        dec (hl)
        jr nz,event
        ld (hl),3
        ld d,a
        ld e,0
        ret
ev1:    ld (last),de
        ld a,18
        ld (rept),a
        ld a,h
        cpl
        and d
        ld d,a
        ld a,l
        cpl
        and e
        ld e,a
        or d
        jr z,event
        ret

waitup: halt                 ; until every key and joystick is let go (5 seconds at most)
        push bc
        push hl
        ld b,250
wu1:    halt
        xor a
        in a,($FE)
        cpl
        and $1F
        jr z,wu2
        djnz wu1
wu2:    pop hl
        pop bc
        ret

;--- settings file ----------------------------------------------------------------------------------------------------
; "P3EB1", 5 keys, number of hidden drives, then unit and name for each; the last byte is 1 for the small font
loadcfg: xor a
        ld (CFG+10),a
        ld hl,cfgname
        ld a,(bootdrv)
        ld (hl),a
        ld bc,$0101
        ld de,$0002
        call dos
        dw DOS_OPEN
        ret nc
        ld bc,$0100
        ld de,512
        ld hl,CFG
        call dos
        dw DOS_READ
        push af
        ld b,1
        call dos
        dw DOS_CLOSE
        pop af
        jr nc,badcfg
        ld hl,CFG
        ld de,t_magic
        ld b,5
lc1:    ld a,(de)
        cp (hl)
        jr nz,badcfg
        inc hl
        inc de
        djnz lc1
        ld a,(CFG+511)
        dec a
        jr nz,lc0
        ld a,SMALLF
        ld (mainwin),a
lc0:
        ld bc,$0500
lc2:    ld a,(hl)
        cp 40
        jr nc,badcfg
        push hl
        ld hl,t_resv
lc3:    cp (hl)
        jr z,lc4
        inc hl
        bit 7,(hl)
        jr z,lc3
        jr lc5
lc4:    ld c,1               ; now a command key
lc5:    pop hl
        inc hl
        djnz lc2
        ld a,(hl)
        cp CFGMAX+1
        jr nc,badcfg
        ld a,c
        or a
        ret nz
        ld hl,CFG+5
        ld de,keys
        ld bc,5
        ldir
        jp setkeys
badcfg: xor a
        ld (CFG+10),a
        ret

applyhide: ld a,(CFG+10)     ; hide the drives named in the settings
        or a
        ret z
        ld b,a
        ld hl,CFG+11
ah1:    push bc
        ld a,(ndrv)
        ld b,a
        ld ix,DRIVES
ah2:    push bc
        push hl
        ld a,(ix+D_UNIT)
        cp (hl)
        jr nz,ah4
        inc hl
        push ix
        pop de
        ex de,hl
        ld bc,D_NAME
        add hl,bc
        ex de,hl
        ld b,16
ah3:    ld a,(de)
        cp (hl)
        jr nz,ah4
        inc hl
        inc de
        djnz ah3
        ld (ix+D_HIDE),1
ah4:    pop hl
        ld de,D_SIZE
        add ix,de
        pop bc
        djnz ah2
        ld de,17
        add hl,de
        pop bc
        djnz ah1
        ret

savecfg: ld hl,CFG
        ld de,CFG+1
        ld bc,511
        ld (hl),0
        ldir
        ld a,(mainwin)
        cp SMALLF
        jr nz,sc0
        ld a,1
        ld (CFG+511),a
sc0:
        ld hl,t_magic
        ld de,CFG
        ld bc,5
        ldir
        ld hl,keys
        ld bc,5
        ldir
        inc de
        ld a,(ndrv)
        or a
        jr z,sc3
        ld b,a
        ld ix,DRIVES
sc1:    push bc
        ld a,(ix+D_HIDE)
        or a
        jr z,sc2
        ld a,(CFG+10)
        cp CFGMAX
        jr nc,sc2
        inc a
        ld (CFG+10),a
        ld a,(ix+D_UNIT)
        ld (de),a
        inc de
        push ix
        pop hl
        ld bc,D_NAME
        add hl,bc
        ld bc,16
        ldir
sc2:    ld bc,D_SIZE
        add ix,bc
        pop bc
        djnz sc1
sc3:    ld hl,t_saving
        call message
        ld hl,cfgname
        ld bc,$0103
        ld de,$0204          ; replace it, without a header
        call dos
        dw DOS_OPEN
        jr nc,sc5
        ld bc,$0100
        ld de,512
        ld hl,CFG
        call dos
        dw DOS_WRITE
        push af
        ld b,1
        call dos
        dw DOS_CLOSE
        pop bc               ; C = flags from the write
        bit 0,c
        jr z,sc4
        ret c
sc4:    ld b,1
        call dos
        dw DOS_ABANDON
sc5:    ld hl,t_nosave
        call message
        ld b,75
sc6:    halt
        djnz sc6
        ret

;--- screen ------------------------------------------------------------------------------------------------------------------
clear:  ld hl,$4000
        ld de,$4001
        ld bc,$17FF
        ld (hl),0
        ldir
        inc hl
        inc de
        ld (hl),a
        ld bc,$02FF
        ldir
        xor a
        out ($FE),a
        ret

frame:  ld a,A_BACK
        call clear
        xor a
        ld b,1
        ld c,A_TITLE
        call rowattr
        ld de,$0001
        ld hl,t_title
        call putsat
        ld hl,$401A          ; the Sinclair stripes
        ld b,5
        ld c,1
fm1:    push bc
        push hl
fm2:    ld (hl),c
        inc h
        ld a,h
        and 7
        jr z,fm3
        sla c
        inc c
        jr fm2
fm3:    pop hl
        inc hl
        pop bc
        djnz fm1
        ld hl,stripes
        ld de,$581A
        ld bc,5
        ldir
        ld a,2
        ld b,1
        ld c,A_DRIVE
        call rowattr
        ld a,MSGROW
        ld b,1
        ld c,A_MSG
        call rowattr
        ld a,22
        ld b,2
        ld c,A_HELP
        call rowattr
        ld de,$1600
        ld hl,t_help1
        call putsat
        ld de,$1700
        ld hl,t_help2
        jp putsat
stripes: db $42,$56,$74,$65,$68
t_title: db "+3e BROWSER",0

drawhead: ld de,$0200        ; "C: GAMES            2 of 5"
        ld (at),de
        ld a,(cur)
        cp $FF
        ret z
        call getdrv
        call space
        ld a,(ix+D_LET)
        or a
        jr nz,dh1
        ld a,'-'
dh1:    call putc
        ld a,':'
        call putc
        call space
        push ix
        pop hl
        ld de,D_NAME
        add hl,de
        ld b,16
        call putn
        ld de,$0216
        ld (at),de
        ld a,(cur)
        inc a
        call putnum
        ld hl,t_of
        call puts
        ld a,(ndrv)
putnum: ld hl,numbuf
        push hl
        call num3
        pop hl
        ld b,3
        jp putn

rowattr: ld l,a              ; rows A.. (B of them) in colour C
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,$5800
        add hl,de
ra1:    ld e,32
ra2:    ld (hl),c
        inc hl
        dec e
        jr nz,ra2
        djnz ra1
        ret

message: ld de,MSGROW*256
        ld (at),de
        push hl
        call blankrow
        pop hl
        ld de,MSGROW*256
putsat: ld (at),de
puts:   ld a,(hl)
        inc hl
        or a
        ret z
        call putc
        jr puts
putn:   ld a,(hl)
        inc hl
        call putc
        djnz putn
        ret
blankrow: ld b,32
spaces: call space
        djnz spaces
        ret
space:  ld a,' '
putc:   push hl              ; one character at (at), in the ROM's character set
        push de
        push bc
        cp 32
        jr c,pc1
        cp 128
        jr c,pc2
pc1:    ld a,'?'
pc2:    ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,$3C00
        add hl,de
        ld de,(at)
        ld a,e
        cp 32
        jr nc,pc4
        inc a
        ld (at),a
        ld a,d
        and 7
        rrca
        rrca
        rrca
        or e
        ld e,a
        ld a,d
        and $18
        or $40
        ld d,a
        ld b,8
pc3:    ld a,(hl)
        ld (de),a
        inc hl
        inc d
        djnz pc3
pc4:    pop bc
        pop de
        pop hl
        ret

num3:   ex de,hl             ; A as 3 digits at HL
        ld l,a
        ld h,0
num3w:  ld a,$FF             ; HL (0-999) as 3 digits at DE, leading zeros blank
        ld bc,100
nu1:    inc a
        or a
        sbc hl,bc
        jr nc,nu1
        add hl,bc
        ld c,' '
        or a
        jr z,nu2
        ld c,'0'
nu2:    add a,c
        ld (de),a
        inc de
        ld a,l
        ld b,$FF
nu3:    inc b
        sub 10
        jr nc,nu3
        add a,10+'0'
        ld l,a
        ld a,b
        or a
        jr nz,nu4
        ld a,c
        cp '0'
        ld a,0
        jr z,nu4
        ld a,' '
        jr nu5
nu4:    add a,'0'
nu5:    ld (de),a
        inc de
        ld a,l
        ld (de),a
        ret

;--- text ------------------------------------------------------------------------------------------------------------------------
t_help1: db " FIRE load  < > drive  F font",0
t_help2: db " D drives K keys R rescan X exit",0
t_blank: db 0
t_search: db " Looking for drives...",0
t_reading: db " Reading the directory...",0
t_prog: db " Checking     of     files",0
t_loading: db " Loading...",0
t_saving: db " Saving settings...",0
t_nosave: db " Settings could not be saved",0
t_none: db " No programs on this drive",0
t_allhid: db " All drives are hidden: press D",0
t_notready: db " No disk in the drive",0
t_nodrive: db " This drive cannot be mounted",0
t_unform: db " This disk is not formatted",0
t_diskerr: db " +3DOS error     on this drive",0
t_need3e: db " Snapshots need the +3e ROMs",0
t_needsd: db " Copy snapshots to the SD card",0
t_drvhead: db " DRIVES",0
t_dhelp1: db " FIRE hides  R rename  D return ",0
t_dhelp2: db " N new  E delete  F format      ",0
t_pneed: db " Partitions need the +3e ROMs",0
t_nocard: db " No card, or it needs FORMAT TO",0
t_which: db " Which card, 1 or 2?",0
t_unset: db " Use FORMAT TO on this card first",0
t_pname: db " Name: ",0
t_psize: db " Size in MB (1-16): ",0
t_psize2: db " It must be 1 to 16: ",0
t_making: db " Creating...",0
t_made: db " Partition created",0
t_deleted: db " Partition deleted",0
t_formed: db " Partition formatted",0
t_delete: db " DELETE ",0
t_format: db " FORMAT ",0
t_rename: db " RENAME ",0
t_newname: db " New name: ",0
t_renamed: db " Partition renamed",0
t_sure: db " All its files will go: Y or N?",0
t_cancel: db " Nothing was changed",0
t_notpart: db " Only for SD card partitions",0
t_inuse: db " The browser is running from it",0
t_exists: db " That name is already used",0
t_noroom: db " Not enough room on the card",0
t_perr: db " Card error     : not done",0
t_shown: db "shown      ",0
t_hidden: db "hidden     ",0
t_notmnt: db "not mounted",0
t_keyhead: db " CHOOSE YOUR KEYS",0
t_press: db " Press a key",0
t_taken: db " That key is in use: try another",0
t_acts: db "Up       ",0,"Down     ",0,"Left     ",0,"Right    ",0,"Load     ",0
t_space: db "SPACE",0
t_symbol: db "SYMBOL SHIFT",0
t_of:   db " of",0
t_kbas: db "BASIC  ",0
t_kz80: db "Z80    ",0
t_ksna: db "SNA    ",0
x_z80:  db "Z80"
x_sna:  db "SNA"
t_size: db "000K",0
t_flop1: db "Floppy disk     "
t_flop2: db "Second floppy   "
t_ram:  db "RAM disk        "
t_magic: db "P3EB1"
t_keys: db "?ZXCVASDFGQWERT1234509876POIUY?LKJH??MNB"
t_resv: db 0,2,7,8,12,13,15,16,17,18,19,20,21,22,23,24,30,32,34,38,$FF ; caps X D F E R 1-0 ENTER K H N
keys:   db 10,5,26,25,35     ; Q A O P SPACE
cfgname: db "A:BROWSER.CFG",$FF
wild:   db "A:*.*",$FF
        db 0
; the small font: characters 32-95, 5 x 6 pixels in the top bits of each byte
font6:
        db $00,$00,$00,$00,$00,$00 ; space
        db $20,$20,$20,$20,$00,$20 ; !
        db $50,$50,$00,$00,$00,$00 ; "
        db $50,$F8,$50,$50,$F8,$50 ; #
        db $20,$78,$A0,$70,$28,$F0 ; $
        db $C8,$D0,$20,$58,$98,$00 ; %
        db $40,$A0,$40,$A8,$90,$68 ; &
        db $20,$20,$40,$00,$00,$00 ; '
        db $10,$20,$40,$40,$20,$10 ; (
        db $40,$20,$10,$10,$20,$40 ; )
        db $00,$50,$20,$F8,$20,$50 ; *
        db $00,$20,$20,$F8,$20,$20 ; +
        db $00,$00,$00,$00,$20,$40 ; ,
        db $00,$00,$00,$F8,$00,$00 ; -
        db $00,$00,$00,$00,$60,$60 ; .
        db $00,$08,$10,$20,$40,$80 ; /
        db $70,$98,$A8,$A8,$C8,$70 ; 0
        db $20,$60,$20,$20,$20,$70 ; 1
        db $70,$88,$08,$30,$40,$F8 ; 2
        db $70,$88,$30,$08,$88,$70 ; 3
        db $10,$30,$50,$90,$F8,$10 ; 4
        db $F8,$80,$F0,$08,$88,$70 ; 5
        db $30,$40,$F0,$88,$88,$70 ; 6
        db $F8,$08,$10,$20,$40,$40 ; 7
        db $70,$88,$70,$88,$88,$70 ; 8
        db $70,$88,$88,$78,$10,$60 ; 9
        db $00,$60,$60,$00,$60,$60 ; :
        db $00,$60,$00,$60,$20,$40 ; semicolon
        db $00,$10,$20,$40,$20,$10 ; <
        db $00,$00,$F8,$00,$F8,$00 ; =
        db $00,$40,$20,$10,$20,$40 ; >
        db $70,$88,$10,$20,$00,$20 ; ?
        db $70,$88,$B8,$B8,$80,$70 ; @
        db $70,$88,$88,$F8,$88,$88 ; A
        db $F0,$88,$F0,$88,$88,$F0 ; B
        db $70,$88,$80,$80,$88,$70 ; C
        db $F0,$88,$88,$88,$88,$F0 ; D
        db $F8,$80,$F0,$80,$80,$F8 ; E
        db $F8,$80,$F0,$80,$80,$80 ; F
        db $70,$88,$80,$98,$88,$78 ; G
        db $88,$88,$F8,$88,$88,$88 ; H
        db $70,$20,$20,$20,$20,$70 ; I
        db $38,$10,$10,$10,$90,$60 ; J
        db $88,$90,$E0,$A0,$90,$88 ; K
        db $80,$80,$80,$80,$80,$F8 ; L
        db $88,$D8,$A8,$A8,$88,$88 ; M
        db $88,$C8,$A8,$98,$88,$88 ; N
        db $70,$88,$88,$88,$88,$70 ; O
        db $F0,$88,$88,$F0,$80,$80 ; P
        db $70,$88,$88,$A8,$90,$68 ; Q
        db $F0,$88,$88,$F0,$90,$88 ; R
        db $78,$80,$70,$08,$08,$F0 ; S
        db $F8,$20,$20,$20,$20,$20 ; T
        db $88,$88,$88,$88,$88,$70 ; U
        db $88,$88,$88,$88,$50,$20 ; V
        db $88,$88,$A8,$A8,$A8,$50 ; W
        db $88,$50,$20,$20,$50,$88 ; X
        db $88,$88,$50,$20,$20,$20 ; Y
        db $F8,$10,$20,$40,$80,$F8 ; Z
        db $70,$40,$40,$40,$40,$70 ; [
        db $00,$80,$40,$20,$10,$08 ; \
        db $70,$10,$10,$10,$10,$70 ; ]
        db $20,$50,$88,$00,$00,$00 ; ^
        db $00,$00,$00,$00,$00,$F8 ; _
codeend:

;--- variables, not saved in the file -------------------------------------------------------------------------------------------------
keytab:   ds 10
newkeys:  ds 5
basicsp:  ds 2
oldalert: ds 2
bootdrv:  ds 1
last:     ds 2
rept:     ds 1
at:       ds 2
cur:      ds 1
oldcur:   ds 1
ndrv:     ds 2
iside:    ds 1
unit:     ds 1
oldfl3:   ds 1
moerr:    ds 1
count:    ds 2
sel:      ds 2
top:      ds 2
ncat:     ds 2
done:     ds 2
ptr:      ds 2
src:      ds 2
dst:      ds 2
errtxt:   ds 2
rowfn:    ds 2
mainwin:  ds 1                ; files shown at once: ROWS, or SMALLF in the small font
window:   ds 1                ; the same for the list now on the screen
at6:      ds 2
x6:       ds 1
changed:  ds 1
numbuf:   ds 3
hdr:      ds 8
maps:     ds 48
buf:      ds 64
notice:   ds 2
pname16:  ds 16
linebuf:  ds 18
linelen:  ds 1
linemax:  ds 1
linepos:  ds 2
varend:
