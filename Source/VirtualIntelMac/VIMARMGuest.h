// Geräte eines ARM-Gasts (Windows 11 ARM, Linux) auf QEMUs "virt"-Maschine mit Apples Hypervisor.
// Reine Funktion, damit sie ohne App geprüft werden kann (Source/tests/test-arm-gast.m).
#pragma once
#import <Foundation/Foundation.h>

static inline NSString *VIMARMOption(NSString *s) { return [s stringByReplacingOccurrencesOfString:@"," withString:@",,"]; }

/// Feste Namen (system-disk, cdrom-device, ethernet, usb, xhci, keyboard, tablet) wie bei den
/// x86-Gästen, damit QMP, Medienwechsel und USB-Durchreichen ohne Sonderfall weiterlaufen.
/// keys: Name, Firmware (nur lesbarer Code), Variables (beschreibbar), Disk, DiskSerial, Optical (optional),
/// ROMs, CPUCount, MemoryMiB, MAC, Network (-netdev), QMP, DebugQMP, Agent, Serial, SMBIOS (eigene Hardwarekennungen, optional), TPM (Socket von swtpm, optional), Unattend (ISO mit Autounattend.xml, optional).
static inline NSArray<NSString *> *VIMARMGuestArguments(NSString *guest,NSDictionary *config,NSDictionary<NSString *,NSString *> *keys) {
    BOOL windows=[guest isEqual:@"win11arm"];
    NSString *(^file)(NSString *)=^NSString *(NSString *key){return VIMARMOption(keys[key]);};
    NSString *format=[config[@"DiskFormat"] isEqual:@"raw"]?@"raw":@"qcow2";
    NSMutableArray<NSString *> *a=[NSMutableArray arrayWithArray:@[
        @"-name",file(@"Name"),
        @"-L",keys[@"ROMs"],
        @"-machine",@"virt",
        // Mit Apples eingebautem Interrupt-Controller bleibt die UEFI-Firmware beim Start von
        // Datenträgern hängen (gemessen mit macOS 27.3), deshalb bildet QEMU ihn nach.
        @"-accel",@"hvf,kernel-irqchip=off",
        @"-cpu",@"host",
        @"-smp",[NSString stringWithFormat:@"%@,sockets=1,cores=%@,threads=1",keys[@"CPUCount"],keys[@"CPUCount"]],
        @"-m",keys[@"MemoryMiB"],
        @"-rtc",windows?@"base=localtime":@"base=utc",
        @"-nodefaults",
        @"-display",@"none",
        @"-drive",[NSString stringWithFormat:@"if=pflash,format=raw,readonly=on,file=%@",file(@"Firmware")],
        @"-drive",[NSString stringWithFormat:@"if=pflash,format=raw,file=%@",file(@"Variables")],
        // usb (Durchreichen) und xhci (Laufwerke, Eingabe) heißen wie bei den x86-Gästen.
        @"-device",@"qemu-xhci,id=usb",
        @"-device",@"qemu-xhci,id=xhci,p2=8,p3=8",
        @"-device",@"usb-kbd,id=keyboard,bus=xhci.0,port=7",
        @"-device",@"usb-tablet,id=tablet,bus=xhci.0,port=8",
        // Windows bringt für virtio-gpu keinen Treiber mit; ramfb zeigt Einrichtung und Desktop.
        @"-device",windows?@"ramfb":@"virtio-gpu-pci",
        @"-device",@"virtio-rng-pci",
    ]];
    NSString *drive=[format isEqual:@"raw"]?
        [NSString stringWithFormat:@"id=system,if=none,format=raw,cache=writeback,file=%@",file(@"Disk")]:
        [NSString stringWithFormat:@"id=system,if=none,format=qcow2,l2-cache-size=16M,refcount-cache-size=4M,discard=unmap,detect-zeroes=unmap,file=%@",file(@"Disk")];
    // NVMe: Windows ARM hat den Treiber an Bord. Linux nimmt das schnellere VirtIO.
    [a addObjectsFromArray:@[@"-drive",drive,@"-device",windows?
        [NSString stringWithFormat:@"nvme,id=system-disk,drive=system,serial=%@,bootindex=1",keys[@"DiskSerial"]]:
        @"virtio-blk-pci,id=system-disk,drive=system,bootindex=1"]];
    NSString *optical=keys[@"Optical"];
    [a addObjectsFromArray:@[
        @"-drive",optical.length?[NSString stringWithFormat:@"id=cdrom,if=none,media=cdrom,format=raw,readonly=on,file=%@",VIMARMOption(optical)]:
            @"id=cdrom,if=none,media=cdrom,readonly=on",
        @"-device",@"usb-bot,id=optical-usb,bus=xhci.0,port=6",
        @"-device",@"scsi-cd,id=cdrom-device,bus=optical-usb.0,drive=cdrom,bootindex=2",
        @"-device",[NSString stringWithFormat:@"virtio-net-pci,id=ethernet,netdev=net0,mac=%@",keys[@"MAC"]],
        @"-netdev",keys[@"Network"],
        @"-device",@"virtio-serial-pci,id=guestserial",
        @"-chardev",[NSString stringWithFormat:@"socket,id=qga0,path=%@,server=on,wait=off",file(@"Agent")],
        @"-device",@"virtserialport,bus=guestserial.0,chardev=qga0,name=org.qemu.guest_agent.0",
        @"-qmp",[NSString stringWithFormat:@"unix:%@,server=on,wait=off",keys[@"QMP"]],
        @"-chardev",[NSString stringWithFormat:@"socket,id=debugqmp,path=%@,server=on,wait=off",file(@"DebugQMP")],
        @"-mon",@"chardev=debugqmp,mode=control",
        @"-serial",[NSString stringWithFormat:@"file:%@",file(@"Serial")],
        @"-monitor",@"none",
        @"-action",@"reboot=shutdown"]];
    // Zweites Laufwerk nur für die Antwortdatei der Windows-Einrichtung; Port 4 lässt dem Durchreichen die ersten.
    if(keys[@"Unattend"].length)
        [a addObjectsFromArray:@[@"-drive",[NSString stringWithFormat:@"id=win11-unattend,if=none,media=cdrom,format=raw,readonly=on,file=%@",file(@"Unattend")],
            @"-device",@"usb-bot,id=unattend-usb,bus=usb.0,port=4",
            @"-device",@"scsi-cd,id=win11-unattend-device,bus=unattend-usb.0,drive=win11-unattend"]];
    if(keys[@"SMBIOS"].length)[a addObjectsFromArray:@[@"-smbios",keys[@"SMBIOS"]]];
    if(keys[@"TPM"].length)
        [a addObjectsFromArray:@[@"-chardev",[NSString stringWithFormat:@"socket,id=tpm,path=%@",file(@"TPM")],
            @"-tpmdev",@"emulator,id=tpm0,chardev=tpm",@"-device",@"tpm-tis-device,tpmdev=tpm0,ppi=off"]];
    if(!config[@"AudioEnabled"]||[config[@"AudioEnabled"] boolValue])
        [a addObjectsFromArray:@[@"-audiodev",@"coreaudio,id=audio0,out.buffer-length=46440,out.buffer-count=8",
            @"-device",@"usb-audio,audiodev=audio0,bus=xhci.0,port=5"]];
    if(config[@"NetworkConnected"]&&![config[@"NetworkConnected"] boolValue])[a addObject:@"-S"];
    return a;
}
