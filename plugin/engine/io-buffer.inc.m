/* plugin/engine/io-buffer.inc.m: a program's own view of a USB buffer's memory (iobuf_map, iobuf_unmap), the same in the four
   drivers (tools/shared.txt), for the driver and the firmware flashers. Who includes it defines LOG(format, ...) first, which
   prints or logs one line; it needs nothing else of theirs. It isn't built on its own: it is part of the includer's one
   translation unit, so its functions stay static and are inlined as the compiler sees fit. The driver's engine doc describes
   this code, and its bug catalogue has its history.

   A buffer from IOUSBHost's ioDataWithCapacity: is the kernel's memory, which macOS maps into the process. On macOS 12 to
   14 the kernel takes that mapping out again as the box goes, on its own time: before the process hears of the removal, and
   though it still holds the object. The object's bytes and mutableBytes then point at nothing, or at whatever the process has
   mapped there since, and no check beforehand can help, as the box can go between the check and the use. So a buffer is never
   read or written through them: iobuf_map maps the same pages a second time, and every read and write goes through that. That
   mapping is the process's own, so it, and the memory under it, stay until iobuf_unmap. The object is still what each request
   is given. Once the box has gone, a request is refused, and the memory is only memory.

   One moment is left: between ioDataWithCapacity: giving the buffer and iobuf_map mapping it. If the box goes there, macOS
   normally refuses the second mapping, and iobuf_map says so; only if another thread were given the same address in between
   would it map that thread's memory instead. */

#ifndef LOG
#error "define LOG(format, ...) before including engine/io-buffer.inc.m"
#endif

#include <mach/mach_vm.h>

/* The process's own mapping of a buffer's first n bytes; NULL, with a line in the log, if macOS refuses it (the box went as
   the buffer was made). */
static uint8_t *iobuf_map(NSMutableData *buf, size_t n) {
    mach_vm_address_t theirs = (mach_vm_address_t)buf.mutableBytes, ours = 0;
    mach_vm_offset_t in_page = theirs & vm_page_mask;
    vm_prot_t now = VM_PROT_NONE, most = VM_PROT_NONE;
    /* The same pages, shared and not copied (the false), wherever there is room. */
    kern_return_t kr = mach_vm_remap(mach_task_self(), &ours, in_page + n, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                     theirs - in_page, false, &now, &most, VM_INHERIT_NONE);
    if (kr == KERN_SUCCESS && (now & (VM_PROT_READ | VM_PROT_WRITE)) == (VM_PROT_READ | VM_PROT_WRITE))
        return (uint8_t *)(ours + in_page);
    if (kr == KERN_SUCCESS) mach_vm_deallocate(mach_task_self(), ours, in_page + n);
    LOG("USB: buffer allocation failed: its memory could not be mapped (%d, access %d)", kr, now);
    return NULL;
}

/* Let go of a mapping, if there is one, and clear the pointer to it: once nothing can be reading or writing through it. n is
   the size it was mapped with: so a constant, never one worked out again from something that may have changed since. */
static void iobuf_unmap(uint8_t **p, size_t n) {
    if (*p) mach_vm_deallocate(mach_task_self(), (mach_vm_address_t)*p, n);
    *p = NULL;
}
