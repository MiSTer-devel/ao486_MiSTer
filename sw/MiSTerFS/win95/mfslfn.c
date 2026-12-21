/*
 * MFSLFN.VXD - the MiSTerFS drive with long file names, for Windows 95
 *
 * MISTERFS.EXE gives DOS a drive whose files are in the shared folder of the
 * MiSTer. A DOS driver only knows 8.3 names, and so does Windows when it goes
 * through one. This driver takes the same drive over when Windows starts, as a
 * network drive of the Installable File System manager, and asks the MiSTer
 * itself with the long-name requests of Main_MiSTer (support/x86/x86_share.cpp).
 * When Windows ends, the drive goes back to MISTERFS.EXE.
 *
 * If the MiSTer does not know these requests, the driver does nothing and the
 * drive stays the one of MISTERFS.EXE.
 *
 * Built with gcc and mkvxd.py, see build.sh.
 */

#include "ifs.h"

#define NET_ID          0x004D0000  /* a network type that no other driver uses */

/* ---- the mailbox of the MiSTer ------------------------------------------ */

#define MAILBOX         0xCE000
#define MAILBOX_LENGTH  0x2000
#define ENABLE          0xA345      /* written once, shows the mailbox to the PC */
#define WAITING         0xA55A

struct mailbox {
	u16 request;        /* number of the request, written last */
	u16 answer;         /* the same number once the answer is there */
	u16 len;
	u8  sequence, drive;
	u16 code;           /* request code, then DOS error code */
	u16 zero;
	u8  data[MAILBOX_LENGTH - 12];
};

/* requests that MISTERFS.EXE uses too */
#define ASK_CLOSE       0x06
#define ASK_READ        0x08
#define ASK_WRITE       0x09
#define ASK_DISKSPACE   0x0C
/* requests with long names */
#define ASK_INFO        0x40
#define ASK_RMDIR       0x41
#define ASK_MKDIR       0x43
#define ASK_CHDIR       0x45
#define ASK_SETSIZE     0x49
#define ASK_SETTIME     0x4E
#define ASK_GETATTR     0x4F
#define ASK_RENAME      0x51
#define ASK_DELETE      0x53
#define ASK_HANDLEINFO  0x54
#define ASK_HANDLETIME  0x55
#define ASK_FINDFIRST   0x5B
#define ASK_FINDNEXT    0x5C
#define ASK_FINDCLOSE   0x5D
#define ASK_NAMES       0x60
#define ASK_OPEN        0x6E

#define BLOCK           7936        /* file data in one request */
#define PATHS           3072        /* room for a request with two paths, or for its answer */
#define MAX_PATH_LENGTH 518         /* of a parsed path, in bytes: 260 characters with "E:" and the final 0 */

struct info {
	u16 attributes, time, date, zero;
	u32 bytes;
};

struct opened {
	u16 key, action;
	struct info info;
};

struct found {
	u16 key, index;
	struct info info;
	char alias[14];
	u16 name[1];
} __attribute__((packed));

/* ---- services ----------------------------------------------------------- */

VXD_FUNCTION(u32,   _MapPhysToLinear, VMM_MapPhysToLinear, (u32 address, u32 length, u32 flags));
VXD_FUNCTION(u32,   _CreateMutex, VMM_CreateMutex, (u32 boost, u32 flags));
VXD_FUNCTION(u32,   _EnterMutex, VMM_EnterMutex, (u32 mutex, u32 flags));
VXD_FUNCTION(u32,   _LeaveMutex, VMM_LeaveMutex, (u32 mutex));
VXD_FUNCTION(u32,   IFSMgr_RegisterNet, IFSMGR_RegisterNet, (fsd_function *connect, u32 version, u32 net));
VXD_FUNCTION(u32,   IFSMgr_InitUseAdd, IFSMGR_InitUseAdd, (struct use_info *, u32 provider, u32 permanent, u32 lana));
VXD_FUNCTION(void *,IFSMgr_GetHeap, IFSMGR_GetHeap, (u32 bytes));
VXD_FUNCTION(void,  IFSMgr_RetHeap, IFSMGR_RetHeap, (void *));
VXD_FUNCTION(u64,   IFSMgr_DosToWin32Time, IFSMGR_DosToWin32Time, (u32 dostime));
VXD_FUNCTION(u32,   UniToBCS, IFSMGR_UniToBCS, (char *to, const u16 *from, u32 bytes, u32 room, u32 oem));
VXD_FUNCTION(u32,   BCSToUni, IFSMGR_BCSToUni, (u16 *to, const char *from, u32 bytes, u32 oem));

static u32 ifsmgr_version(void)
{
	u32 version;
	asm volatile(VXD_CALL(IFSMGR_Get_Version) "jnc 1f\n\txorl %%eax, %%eax\n1:"
		: "=a"(version) : : "ecx", "edx", "cc", "memory");
	return version;
}

static u32 milliseconds(void)
{
	u32 ms;
	asm volatile(VXD_CALL(VMM_Get_System_Time) : "=a"(ms) : : "ecx", "edx", "cc", "memory");
	return ms;
}

static void let_others_run(void)
{
	asm volatile(VXD_CALL(VMM_Release_Time_Slice) : : : "eax", "ecx", "edx", "cc", "memory");
}

/* Runs a DOS interrupt while Windows starts */
struct dos_regs { u32 eax, ebx, ecx, es; };
void dos_interrupt(u32 number, struct dos_regs *);

asm(".text\n"
"dos_interrupt:\n"
"	pushal\n"
"	subl $0x6C, %esp\n"             /* a copy of the registers of DOS */
"	movl %esp, %edi\n"
"	" VXD_CALL(VMM_Save_Client_State)
"	" VXD_CALL(VMM_Begin_Nest_V86_Exec)
"	movl dos_client, %ebp\n"
"	movl 0x6C+32+8(%esp), %esi\n"
"	movl 0(%esi), %eax\n"
"	movl %eax, 0x1C(%ebp)\n"
"	movl 4(%esi), %eax\n"
"	movl %eax, 0x10(%ebp)\n"
"	movl 8(%esi), %eax\n"
"	movl %eax, 0x18(%ebp)\n"
"	movl 0x6C+32+4(%esp), %eax\n"
"	" VXD_CALL(VMM_Exec_Int)
"	movl dos_client, %ebp\n"
"	movl 0x6C+32+8(%esp), %esi\n"
"	movl 0x1C(%ebp), %eax\n"
"	movl %eax, 0(%esi)\n"
"	movl 0x10(%ebp), %eax\n"
"	movl %eax, 4(%esi)\n"
"	movl 0x18(%ebp), %eax\n"
"	movl %eax, 8(%esi)\n"
"	movzwl 0x38(%ebp), %eax\n"
"	movl %eax, 12(%esi)\n"
"	" VXD_CALL(VMM_End_Nest_Exec)
"	movl %esp, %esi\n"
"	" VXD_CALL(VMM_Restore_Client_State)
"	addl $0x6C, %esp\n"
"	popal\n"
"	ret\n");

/* ---- memory ------------------------------------------------------------- */

static void copy(volatile void *to, const volatile void *from, u32 bytes)
{
	u32 dwords = bytes / 4;
	bytes &= 3;
	asm volatile("rep movsl\n\tmovl %3, %%ecx\n\trep movsb"
		: "+D"(to), "+S"(from), "+c"(dwords) : "r"(bytes) : "memory", "cc");
}

static void clear(void *to, u32 bytes)
{
	asm volatile("rep stosb" : "+D"(to), "+c"(bytes) : "a"(0) : "memory", "cc");
}

static u32 smaller(u32 a, u32 b)
{
	return a < b ? a : b;
}

/* ---- requests to the MiSTer --------------------------------------------- */

/* A request, replaced by its answer. IFSMGR's heap is always present in memory:
 * touching a page that Windows has to load first could lead back to this driver,
 * so the mailbox is never copied from or to the memory of a program. */
struct request {
	u32 room, len;
	u8  data[1];
};

u32 dos_client;                 /* registers of DOS while Windows starts */
static volatile struct mailbox *box;
static u32 mutex;               /* one request at a time */
u32 running;                    /* Windows has started */
static u16 late;                /* a request given up, that the MiSTer may still answer */
static u8 drive, sequence;

static struct request *new_request(u32 room)
{
	struct request *rq = IFSMgr_GetHeap(sizeof *rq + room + 2);
	if (rq) {
		rq->room = room;
		rq->len = 0;
	}
	return rq;
}

static void add(struct request *rq, u32 dword)
{
	*(u32 *)(rq->data + rq->len) = dword;
	rq->len += 4;
}

/* Waits for the answer to a request */
static int answered(u16 number, u32 limit)
{
	const u32 start = milliseconds();
	u32 turns = 0;

	while (box->answer != number) {
		const u32 waited = milliseconds() - start;
		/* the number of turns is for a clock that stands still */
		if (waited >= limit || ++turns > limit * 5000) return 0;
		/* most answers come at once, the other programs run during the slow ones */
		if (waited >= 30 && running) let_others_run();
	}
	return 1;
}

/* Sends a request and waits for its answer. Returns a DOS error code. */
static u32 ask_within(u32 limit, u32 code, struct request *rq)
{
	u32 error = ERROR_NOT_READY;
	u16 number;

	_EnterMutex(mutex, BLOCK_SVC_INTS | BLOCK_ENABLE_INTS);

	/* the MiSTer may still write the answer to a request that took too long */
	if (!late || answered(late, 100)) {
		box->len = rq->len;
		box->sequence = ++sequence;
		box->drive = drive;
		box->code = code;
		copy(box->data, rq->data, rq->len);

		number = box->request + 1;
		number = (number + 77) << 8 | (number & 0xFF);
		box->answer = WAITING;
		box->request = number;

		late = number;
		rq->len = 0;
		if (answered(number, limit)) {
			late = 0;
			error = box->code;
			rq->len = smaller(box->len, rq->room);
			copy(rq->data, box->data, rq->len);
		}
		*(u16 *)(rq->data + rq->len) = 0;
	}

	_LeaveMutex(mutex);
	return error == 0xFFFF ? ERROR_INVALID_FUNCTION : error;
}

static u32 ask(u32 code, struct request *rq)
{
	return ask_within(10000, code, rq);
}

/* A request with the key of an open file or of a search, and up to 8 more bytes.
 * info, if any, is for the answer. */
static u32 ask_key(u32 code, u32 key, u32 value, struct info *info)
{
	struct request *rq = new_request(32);
	u32 error = ERROR_NOT_ENOUGH_MEMORY;

	if (rq) {
		add(rq, key);
		add(rq, value);
		error = ask(code, rq);
		if (info) copy(info, rq->data, sizeof *info);
		IFSMgr_RetHeap(rq);
	}
	return error;
}

/* ---- paths -------------------------------------------------------------- */

/* The last name of the path in the case the program gave it, for a new file */
static const u16 *typed_name(const struct ioreq *ir)
{
	return (ir->attr & FILE_FLAG_KEEP_CASE) ? ir->name : 0;
}

/* Adds "\NAME\NAME" to a request. `last`, if any, replaces the last name: it has
 * the same length. */
static u32 add_path(struct request *rq, const parsed_path *path, const u16 *last)
{
	u16 *out = (u16 *)(rq->data + rq->len);
	u32 pos;

	if (path[0] > MAX_PATH_LENGTH) return ERROR_PATH_NOT_FOUND;

	for (pos = 4; pos < path[0];) {
		const u16 *from = (const u16 *)((const u8 *)path + pos);
		const u32 bytes = from[0];
		u32 i;

		if (bytes < 2) return ERROR_PATH_NOT_FOUND;
		from = (last && pos == path[1]) ? last : from + 1;
		*out++ = '\\';
		for (i = 2; i < bytes; i += 2) *out++ = *from++;
		pos += bytes;
	}
	*out++ = 0;
	rq->len = (u8 *)out - rq->data;
	return 0;
}

/* A request about the path of ir, after a first dword for some of them */
static u32 ask_path(u32 code, struct ioreq *ir, const u32 *first, const u16 *last, struct info *info)
{
	struct request *rq = new_request(PATHS);
	u32 error = ERROR_NOT_ENOUGH_MEMORY;

	if (rq) {
		if (first) add(rq, *first);
		error = add_path(rq, ir->path, last);
		if (!error) error = ask(code, rq);
		if (!error && info) copy(info, rq->data, sizeof *info);
		IFSMgr_RetHeap(rq);
	}
	return error;
}

/* Can Windows write this name in its code page? */
static int writable(const u16 *name, u32 chars)
{
	struct { char bcs[600]; u16 back[300]; } *t;
	u32 i, ok = 1;

	for (i = 0; i < chars && name[i] < 0x80; i++);
	if (i == chars) return 1;

	t = IFSMgr_GetHeap(sizeof *t);
	if (!t) return 0;
	BCSToUni(t->back, t->bcs, UniToBCS(t->bcs, name, chars * 2, sizeof t->bcs - 1, 0), 0);
	for (i = 0; i < chars; i++) if (t->back[i] != name[i]) ok = 0;
	IFSMgr_RetHeap(t);
	return ok;
}

static u32 put_alias(u16 *to, const char *alias)
{
	u32 chars;
	for (chars = 0; chars < 13 && alias[chars]; chars++) to[chars] = (u8)alias[chars];
	to[chars] = 0;
	return chars;
}

/* Copies a long name, or its 8.3 alias if Windows cannot write the long one.
 * Returns its number of characters. */
static u32 put_name(u16 *to, const u16 *name, const char *alias)
{
	u32 chars;
	for (chars = 0; name[chars]; chars++);
	if (chars > 255 || !writable(name, chars)) return put_alias(to, alias);
	copy(to, name, chars * 2 + 2);
	return chars;
}

/* The path with the names of the MiSTer, long or 8.3 */
static u32 real_path(parsed_path *to, const parsed_path *path, int long_names)
{
	struct request *rq = new_request(PATHS);
	parsed_path *out = IFSMgr_GetHeap(MAX_PATH_LENGTH + 2 + 2 * 256);
	u32 error = ERROR_NOT_ENOUGH_MEMORY;

	if (rq && out) {
		error = add_path(rq, path, 0);
		if (!error) error = ask(ASK_NAMES, rq);
		if (!error) {
			u32 pos = 0, total = 4, last = 4;

			while (pos + 16 < rq->len && total <= MAX_PATH_LENGTH) {
				const char *alias = (char *)rq->data + pos;
				const u16 *name = (u16 *)(alias + 14);
				u16 *element = (u16 *)((u8 *)out + total);

				element[0] = 2 + 2 * (long_names ? put_name(element + 1, name, alias) : put_alias(element + 1, alias));
				last = total;
				total += element[0];
				for (pos += 16; *name; name++) pos += 2;
			}
			if (total > MAX_PATH_LENGTH) error = ERROR_PATH_NOT_FOUND;
			else {
				out[0] = total;
				out[1] = last;
				*(u16 *)((u8 *)out + total) = 0;
				copy(to, out, total + 2);
			}
		}
	}
	if (out) IFSMgr_RetHeap(out);
	if (rq) IFSMgr_RetHeap(rq);
	return error;
}

/* ---- open files ---------------------------------------------------------- */

/* Each function below returns its error code and leaves it in the request too */
static int result(struct ioreq *ir, u32 error)
{
	ir->error = error;
	return error;
}

static int fs_nothing(struct ioreq *ir)
{
	return result(ir, 0);
}

static int fs_unsupported(struct ioreq *ir)
{
	return result(ir, ERROR_INVALID_FUNCTION);
}

struct file {
	u32 key;
	parsed_path path[1];
};

static u32 file_key(const struct ioreq *ir)
{
	return ((const struct file *)ir->fh)->key;
}

static u32 dos_time(const struct info *info)
{
	return info->time | info->date << 16;
}

static int fs_read(struct ioreq *ir)
{
	const u32 block = smaller(ir->length, BLOCK);
	struct request *rq;
	u32 done = 0, error = 0;

	/* 0 bytes: the file is about to be mapped in memory, nothing to prepare here */
	if (!block) return result(ir, 0);

	rq = new_request(block + 8);
	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);

	while (done < ir->length) {
		const u32 bytes = smaller(ir->length - done, block);

		rq->len = 0;
		add(rq, ir->pos + done);
		add(rq, file_key(ir) | bytes << 16);
		error = ask(ASK_READ, rq);
		if (error) break;

		copy((u8 *)ir->data + done, rq->data, smaller(rq->len, bytes));
		done += smaller(rq->len, bytes);
		if (rq->len < bytes) break;
	}
	IFSMgr_RetHeap(rq);

	if (done) error = 0;
	ir->length = done;
	ir->pos += done;
	return result(ir, error);
}

static int fs_write(struct ioreq *ir)
{
	const u32 block = smaller(ir->length, BLOCK);
	struct request *rq;
	u32 done = 0, error = 0;

	/* 0 bytes: the file ends here */
	if (!block) return result(ir, ask_key(ASK_SETSIZE, file_key(ir), ir->pos, 0));

	rq = new_request(block + 8);
	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);

	while (done < ir->length) {
		const u32 bytes = smaller(ir->length - done, block);

		rq->len = 0;
		add(rq, ir->pos + done);
		add(rq, file_key(ir) | bytes << 16);
		copy(rq->data + 8, (u8 *)ir->data + done, bytes);
		rq->len += bytes;
		error = ask(ASK_WRITE, rq);
		if (error) break;

		done += smaller(*(u16 *)rq->data, bytes);
		if (*(u16 *)rq->data < bytes) break;
	}
	IFSMgr_RetHeap(rq);

	ir->length = done;
	ir->pos += done;
	return result(ir, error);
}

static int fs_seek(struct ioreq *ir)
{
	struct info info;
	u32 error;

	if (ir->flags != FILE_END) return result(ir, 0);

	error = ask_key(ASK_HANDLEINFO, file_key(ir), 0, &info);
	if (error) return result(ir, error);
	if ((s32)ir->pos < 0 && 0 - ir->pos > info.bytes) return result(ir, ERROR_SEEK);
	ir->pos += info.bytes;
	return result(ir, 0);
}

static int fs_close(struct ioreq *ir)
{
	if (ir->flags == CLOSE_FINAL) {
		ask_key(ASK_CLOSE, file_key(ir), 0, 0);
		IFSMgr_RetHeap((void *)ir->fh);
	}
	return result(ir, 0);
}

static int fs_times(struct ioreq *ir)
{
	struct info info;
	u32 error = 0;

	switch (ir->flags) {
	case 0: /* last change */
		error = ask_key(ASK_HANDLEINFO, file_key(ir), 0, &info);
		ir->dostime = dos_time(&info);
		ir->options = 0;
		break;
	case 1:
		error = ask_key(ASK_HANDLETIME, file_key(ir) | ir->dostime << 16, ir->dostime >> 16, 0);
		break;
	case 4: /* last access, creation: not known */
	case 6:
		ir->dostime = 0;
		ir->options = 0;
		break;
	}
	return result(ir, error);
}

static int fs_enumerate(struct ioreq *ir)
{
	const struct file *f = (const struct file *)ir->fh;
	struct file_info *out = ir->data;
	struct info info;
	u32 error;

	switch (ir->flags) {
	case 0:
		error = ask_key(ASK_HANDLEINFO, f->key, 0, &info);
		if (error) return result(ir, error);
		clear(out, sizeof *out);
		out->attributes = info.attributes;
		out->written = IFSMgr_DosToWin32Time(dos_time(&info));
		out->size_low = info.bytes;
		out->links = 1;
		out->index_low = f->key;
		return result(ir, 0);
	case 1:
		copy(ir->path, f->path, f->path[0] + 2);
		return result(ir, 0);
	}
	return result(ir, ERROR_INVALID_FUNCTION);
}

static const struct hndlmisc file_misc = {
	IFS_VERSION, IFS_REVISION, 8,
	fs_seek, fs_close, fs_nothing, fs_nothing, fs_times, fs_unsupported, fs_unsupported, fs_enumerate
};

static const struct hndlfunc file_functions = { fs_read, fs_write, &file_misc };

static int fs_open(struct ioreq *ir)
{
	const u16 *last = typed_name(ir);
	struct request *rq;
	struct file *f;
	u32 error = ERROR_NOT_ENOUGH_MEMORY;

	if (!ir->path || (ir->attr & 0xFF) == ATTR_LABEL) return result(ir, ERROR_ACCESS_DENIED);

	rq = new_request(PATHS);
	f = IFSMgr_GetHeap(sizeof *f + ir->path[0]);
	if (rq && f) {
		add(rq, (ir->options & 0xFF) | (ir->flags & 3) << 16);
		error = add_path(rq, ir->path, last);
		if (!error) error = ask(ASK_OPEN, rq);
		if (!error) {
			const struct opened *o = (struct opened *)rq->data;

			f->key = o->key;
			copy(f->path, ir->path, ir->path[0] + 2);
			if (last && ir->path[0] > 4) {
				u16 *element = (u16 *)((u8 *)f->path + f->path[1]);
				copy(element + 1, last, element[0] - 2);
			}
			ir->fh = (u32)f;
			ir->options = o->action;
			ir->size = o->info.bytes;
			ir->attr = o->info.attributes;
			ir->dostime = dos_time(&o->info);
			if (ir->hfunc) *ir->hfunc = file_functions;
		}
	}
	if (f && error) IFSMgr_RetHeap(f);
	if (rq) IFSMgr_RetHeap(rq);
	return result(ir, error);
}

/* ---- searches ------------------------------------------------------------ */

#define SEARCH      0x10000     /* so that a search is never number 0 */

static u32 start_search(struct request *rq, const struct ioreq *ir, int dos_names)
{
	u32 error;
	add(rq, (ir->attr & 0xFFFF) | dos_names << 16);
	error = add_path(rq, ir->path, 0);
	return error ? error : ask(ASK_FINDFIRST, rq);
}

static u32 next_found(struct request *rq, u32 key, u32 index)
{
	rq->len = 0;
	add(rq, (key & 0xFFFF) | index << 16);
	return ask(ASK_FINDNEXT, rq);
}

static void give_found(struct ioreq *ir, const struct request *rq)
{
	const struct found *found = (const struct found *)rq->data;
	struct find_data *out = ir->data;

	clear(out, sizeof *out);
	out->attributes = found->info.attributes;
	out->written = IFSMgr_DosToWin32Time(dos_time(&found->info));
	out->size_low = found->info.bytes;
	put_name(out->name, found->name, found->alias);
	put_alias(out->alias, found->alias);
}

static int fs_findnext(struct ioreq *ir)
{
	struct request *rq = new_request(PATHS);
	u32 error;

	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);
	error = next_found(rq, ir->fh, 0xFFFF);
	if (!error) give_found(ir, rq);
	IFSMgr_RetHeap(rq);
	return result(ir, error);
}

static int fs_findclose(struct ioreq *ir)
{
	if (ir->fh != SEARCH) ask_key(ASK_FINDCLOSE, ir->fh & 0xFFFF, 0, 0);
	return result(ir, 0);
}

static const struct hndlmisc find_misc = {
	IFS_VERSION, IFS_REVISION, 8,
	fs_unsupported, fs_findclose, fs_unsupported, fs_unsupported,
	fs_unsupported, fs_unsupported, fs_unsupported, fs_unsupported
};

static const struct hndlfunc find_functions = { fs_findnext, fs_unsupported, &find_misc };

static int fs_findopen(struct ioreq *ir)
{
	struct request *rq = new_request(PATHS);
	u32 error;

	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);
	error = start_search(rq, ir, !(ir->attr & (FILE_FLAG_KEEP_CASE | FILE_FLAG_IS_LFN)));
	if (error == ERROR_NO_MORE_FILES) error = ERROR_FILE_NOT_FOUND;
	if (!error) {
		give_found(ir, rq);
		ir->fh = SEARCH | ((struct found *)rq->data)->key;
		if (ir->hfunc) *ir->hfunc = find_functions;
	}
	IFSMgr_RetHeap(rq);
	return result(ir, error);
}

/* The searches of DOS programs: 8.3 names, and all that is needed to go on is in
 * the memory of the program */
static int fs_search(struct ioreq *ir)
{
	struct srch_entry *entry = ir->data;
	struct request *rq = new_request(PATHS);
	u32 error;

	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);
	if (ir->flags) error = next_found(rq, entry->key, entry->index);
	else {
		ir->attr &= 0xFF;
		entry->include = ir->attr;
		error = start_search(rq, ir, 1);
		if (error == ERROR_FILE_NOT_FOUND) error = ERROR_NO_MORE_FILES;
	}
	if (!error) {
		const struct found *found = (struct found *)rq->data;

		entry->key = found->key;
		entry->index = found->index;
		entry->found = found->info.attributes;
		entry->time = found->info.time;
		entry->date = found->info.date;
		entry->bytes = found->info.bytes;
		copy(entry->name, found->alias, sizeof entry->name);
	}
	IFSMgr_RetHeap(rq);
	return result(ir, error);
}

/* ---- names --------------------------------------------------------------- */

static int fs_delete(struct ioreq *ir)
{
	/* IFSMGR then looks for the files itself and deletes them one by one */
	if (ir->attr & FILE_FLAG_WILDCARDS) return result(ir, ERROR_INVALID_FUNCTION);
	if ((ir->attr & 0xFF) == ATTR_LABEL) return result(ir, ERROR_ACCESS_DENIED);
	return result(ir, ask_path(ASK_DELETE, ir, 0, 0, 0));
}

static int fs_rename(struct ioreq *ir)
{
	struct request *rq;
	u32 error;

	if (ir->attr & FILE_FLAG_WILDCARDS) return result(ir, ERROR_INVALID_FUNCTION);
	if ((ir->attr & 0xFF) == ATTR_LABEL) return result(ir, ERROR_ACCESS_DENIED);

	rq = new_request(PATHS);
	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);
	error = add_path(rq, ir->path, 0);
	if (!error) error = add_path(rq, ir->path2, typed_name(ir));
	if (!error) error = ask(ASK_RENAME, rq);
	IFSMgr_RetHeap(rq);
	return result(ir, error);
}

static int fs_dir(struct ioreq *ir)
{
	switch (ir->flags) {
	case 0: return result(ir, ask_path(ASK_MKDIR, ir, 0, typed_name(ir), 0));
	case 1: return result(ir, ask_path(ASK_RMDIR, ir, 0, 0, 0));
	case 2: return result(ir, ask_path(ASK_CHDIR, ir, 0, 0, 0));
	case 3: return result(ir, real_path(ir->path2, ir->path, 0));
	case 4:
		/* this one may not fail */
		if (real_path(ir->path2, ir->path, 1) && ir->path2 != ir->path) copy(ir->path2, ir->path, ir->path[0] + 2);
		return result(ir, 0);
	}
	return result(ir, ERROR_INVALID_FUNCTION);
}

static int fs_attributes(struct ioreq *ir)
{
	struct info info;
	u32 error;

	if (ir->flags == 3) return result(ir, ask_path(ASK_SETTIME, ir, &ir->dostime, 0, 0));

	error = ask_path(ASK_GETATTR, ir, 0, 0, &info);
	if (error) return result(ir, error);

	switch (ir->flags) {
	case 0:
		ir->attr = info.attributes;
		break;
	case 2:
		ir->size = info.bytes;
		break;
	case 4: /* last change, then last access and creation, which are not known */
	case 6:
	case 8:
		ir->dostime = ir->flags == 4 ? dos_time(&info) : 0;
		ir->options = 0;
		break;
	/* the attributes (1), last access (5) and creation (7) cannot be set: no
	 * error, so that programs go on as they do with MISTERFS.EXE */
	}
	return result(ir, 0);
}

/* ---- the drive ----------------------------------------------------------- */

/* "\\MISTERFS\SHARED" as IFSMGR writes it */
static const u16 resource_path[] = {
	38, 24,
	20, '\\', 'M', 'I', 'S', 'T', 'E', 'R', 'F', 'S',
	14, 'S', 'H', 'A', 'R', 'E', 'D',
	0
};

static u32 resource;            /* what IFSMGR calls the drive, 0: not connected */

static int fs_diskinfo(struct ioreq *ir)
{
	struct request *rq = new_request(32);
	u32 cluster;

	if (!rq) return result(ir, ERROR_NOT_ENOUGH_MEMORY);
	cluster = ask(ASK_DISKSPACE, rq);     /* sectors in a cluster, not an error */
	if (rq->len == 6) {
		const u16 *a = (u16 *)rq->data;
		ir->size = a[0];
		ir->length = a[1];
		ir->numfree = a[2];
		ir->options = cluster;
		ir->data = 0;
		cluster = 0;
	}
	IFSMgr_RetHeap(rq);
	return result(ir, cluster);
}

static int fs_query(struct ioreq *ir)
{
	if (ir->options == 2) {
		copy(ir->data, "FAT", smaller(ir->length, 4));
		ir->length = 260 << 16 | 255;   /* longest path and longest name */
		ir->options = FS_CASE_IS_PRESERVED | FS_VOL_SUPPORTS_LONG_NAMES;
		ir->pos = 0;
		return result(ir, 0);
	}
	if (ir->options > 2) return result(ir, ERROR_INVALID_FUNCTION);

	if (ir->path) copy(ir->path, resource_path, sizeof resource_path);
	ir->fh = resource;
	if (ir->options == 1) {
		ir->flags = RESTYPE_DISK;
		ir->options = 0;
	}
	return result(ir, 0);
}

static int fs_disconnect(struct ioreq *ir)
{
	resource = 0;
	return result(ir, 0);
}

static const struct volfunc volume_functions = {
	IFS_VERSION, IFS_REVISION, 15,
	fs_delete, fs_dir, fs_attributes, fs_nothing, fs_diskinfo, fs_open, fs_rename,
	fs_search, fs_query, fs_disconnect, fs_unsupported, fs_unsupported, fs_unsupported, fs_findopen, fs_unsupported
};

/* IFSMGR asks every network driver about each network name it does not know */
static int fs_connect(struct ioreq *ir)
{
	const u8 *path = (u8 *)ir->path, *ours = (u8 *)resource_path;
	u32 i;

	for (i = 4; i < 38; i++) {
		const u32 c = path[i] - ours[i];
		if (c && (c != 0x20 || ours[i] < 'A')) return result(ir, ERROR_BAD_NETPATH);
	}
	if (ir->path[0] > 38 && !(ir->options & CONNECT_DEEPER)) return result(ir, ERROR_INVALID_PARAMETER);
	if (ir->flags != RESTYPE_WILD && ir->flags != RESTYPE_DISK) return result(ir, ERROR_BAD_DEV_TYPE);
	if (!resource) {
		if (ir->options & CONNECT_KNOWN_ONLY) return result(ir, ERROR_NOT_CONNECTED);
		resource = ir->fh;
	}

	ir->length = 2;                 /* names used: the server and the share */
	ir->flags = RESTYPE_DISK;
	ir->rh = 1;
	ir->fh = resource;
	ir->vfunc = &volume_functions;
	return result(ir, 0);
}

/* ---- start and end ------------------------------------------------------- */

#define DRIVE_ENTRY     0x58        /* length of DOS's description of a drive */
#define DRIVE_FLAGS     0x43

static u8 saved_entry[DRIVE_ENTRY];
static u8 *drive_entry;             /* 0: the driver does nothing */

/* The drive letter of MISTERFS.EXE, or 0xFF */
static u32 dos_driver_drive(const u8 *dos_memory)
{
	struct dos_regs r;
	u32 id;

	for (id = 0xC0; id <= 0xFF; id++) {
		r.eax = id << 8;
		r.ebx = r.ecx = 0;
		dos_interrupt(0x2F, &r);
		if ((u8)r.eax == 0xFF && (u16)r.ebx == 0x4D86 && (u16)r.ecx == 0x7E1) {
			r.eax = id << 8 | 1;
			r.ecx = 0x4D86;
			dos_interrupt(0x2F, &r);
			return dos_memory[((u16)r.ebx << 4) + (u16)r.ecx + 9];
		}
	}
	return 0xFF;
}

/* vm is the control block of the system virtual machine, client its registers */
void start(const u32 *vm, u32 client)
{
	static struct use_info use;
	struct request *rq;
	struct dos_regs r;
	u8 *dos_memory = (u8 *)vm[1], *entries;
	u32 drives, provider;

	if (!ifsmgr_version()) return;
	dos_client = client;

	box = (struct mailbox *)_MapPhysToLinear(MAILBOX, MAILBOX_LENGTH, 0);
	mutex = _CreateMutex(0, 0);
	if ((u32)box == 0xFFFFFFFF || !mutex) return;

	/* DOS's list of drives */
	r.eax = 0x5200;
	r.ebx = r.ecx = 0;
	dos_interrupt(0x21, &r);
	entries = dos_memory + ((u16)r.es << 4) + (u16)r.ebx;
	drives = entries[0x21];
	entries = dos_memory + (*(u16 *)(entries + 0x18) << 4) + *(u16 *)(entries + 0x16);

	/* the drive of MISTERFS.EXE, else the first free letter from E: */
	drive = dos_driver_drive(dos_memory);
	if (drive == 0xFF) {
		box->request = ENABLE;
		for (drive = 4; drive < drives && *(u16 *)(entries + drive * DRIVE_ENTRY + DRIVE_FLAGS); drive++);
	}
	if (drive >= drives) return;

	rq = new_request(32);
	if (!rq) return;
	if (!ask_within(500, ASK_INFO, rq) && rq->len >= 8 && *(u32 *)rq->data == 0x4E464C4D /* "MLFN" */) {
		drive_entry = entries + drive * DRIVE_ENTRY;
	}
	IFSMgr_RetHeap(rq);
	if (!drive_entry) return;

	/* IFSMGR only gives a letter that DOS does not use */
	copy(saved_entry, drive_entry, DRIVE_ENTRY);
	*(u16 *)(drive_entry + DRIVE_FLAGS) = 0;

	use.local[0] = 'A' + drive;
	use.local[1] = ':';
	use.remote = "\\\\MISTERFS\\SHARED";
	use.res_type = RESTYPE_DISK;
	provider = IFSMgr_RegisterNet(fs_connect, IFSMGRVERSION, NET_ID);
	if (provider == 0xFFFFFFFF || IFSMgr_InitUseAdd(&use, provider, 1, 0xFF)) {
		copy(drive_entry, saved_entry, DRIVE_ENTRY);
		drive_entry = 0;
	}
}

/* Windows ends: the drive is the one of MISTERFS.EXE again */
void stop(void)
{
	if (drive_entry) copy(drive_entry, saved_entry, DRIVE_ENTRY);
}

void control(void);

asm(".text\n"
"control:\n"
"	cmpl $" VXD_STR(Device_Init) ", %eax\n"
"	je 1f\n"
"	cmpl $" VXD_STR(System_Exit) ", %eax\n"
"	je 2f\n"
"	cmpl $" VXD_STR(Sys_Critical_Exit) ", %eax\n"
"	je 2f\n"
"	cmpl $" VXD_STR(Init_Complete) ", %eax\n"
"	jne 3f\n"
"	movl $1, running\n"
"3:	clc\n"
"	ret\n"
"1:	pushal\n"
"	cld\n"
"	pushl %ebp\n"
"	pushl %ebx\n"
"	call start\n"
"	addl $8, %esp\n"
"	popal\n"
"	clc\n"
"	ret\n"
"2:	pushal\n"
"	cld\n"
"	call stop\n"
"	popal\n"
"	clc\n"
"	ret\n");

struct vxd_desc MFSLFN_DDB = {
	.sdk_version = 0x0400,
	.major = 1,
	.name = "MFSLFN  ",
	.init_order = 0xA0021100,       /* after IFSMGR */
	.control = control,
	.prev = "verP",
	.size = sizeof(struct vxd_desc),
	.reserved = "1vsR2vsR3vsR"
};
