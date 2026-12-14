// SPDX-License-Identifier: MIT
/*
 * input-boost: faster clocks while someone uses the phone.
 *
 * Android raises its CPU and GPU minimums while the screen is touched
 * (PowerHAL's scroll and animation boosts). This does the same with mainline
 * interfaces:
 * - cpu.uclamp.min in the cgroups of the user session: schedutil runs their
 *   runnable threads at no less than that utilization, and a value above a
 *   little core's capacity moves them to the big cores;
 * - any sysfs file, such as a GPU's devfreq min_freq.
 *
 * A boost starts with an event from an input device that has keys, buttons
 * or touch positions, and ends a hold time after the last one. Touches count
 * only while a display is lit (a DRM connector's DPMS state is On), so a
 * phone in a pocket stays slow. While boosted, the devices aren't polled:
 * their queued events are read once per hold time.
 *
 * App launches can boost too (PowerHAL's launch boost): systemd starts every
 * app in a cgroup of its own, so a cgroup that appears below a `cgroup`
 * directory while a display is lit boosts for the launch time.
 *
 * Usage: input-boost [CONFIG], by default /etc/input-boost.conf, with one
 * setting per line (lines starting with # are comments):
 *   hold MS                the hold time (400)
 *   launch MS              the launch time (0: launches aren't watched)
 *   uclamp PERCENT         cpu.uclamp.min while boosted (0 after)
 *   cgroup DIR             a cgroup v2 directory that gets it, with its
 *                          ancestors (each caps its children's value) and
 *                          its descendants that have the cpu controller
 *   write PATH BOOST IDLE  a file to write while boosted, and after
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/input.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define MAX_INPUTS	32
#define MAX_ITEMS	16
#define MAX_DIRS	1024
#define LONG_BITS	(8 * sizeof(long))
#define TEST(bit, map)	(((map)[(bit) / LONG_BITS] >> ((bit) % LONG_BITS)) & 1)

static long hold = 400, launch;
static char *uclamp;
static char *cgroups[MAX_ITEMS];
static int ncgroups;
static struct {
	char *path, *boost, *idle;
	bool warned;
} files[MAX_ITEMS];
static int nfiles;

/* pfd[0] watches /dev/input and the cgroups, the others are input devices */
static struct pollfd pfd[1 + MAX_INPUTS];
static bool positions[1 + MAX_INPUTS];	/* a touch device: needs a lit display */
static int npfd = 1, input_wd;
static struct {
	int wd;
	char *path;
} dirs[MAX_DIRS];	/* the cgroups watched for launches */
static int ndirs, walked;
static volatile sig_atomic_t quit;

static char *copy(const char *s)
{
	char *p = strdup(s);

	if (!p) {
		fprintf(stderr, "input-boost: out of memory\n");
		exit(1);
	}
	return p;
}

static void load(const char *name)
{
	char line[512], key[16], a[256], b[32], c[32], *end;
	FILE *f = fopen(name, "re");
	int n, nr = 0;
	bool ok;

	if (!f) {
		fprintf(stderr, "input-boost: %s: %s\n", name, strerror(errno));
		exit(1);
	}
	while (fgets(line, sizeof(line), f)) {
		nr++;
		n = sscanf(line, "%15s %255s %31s %31s", key, a, b, c);
		if (n < 1 || key[0] == '#')
			continue;
		ok = n == 2;
		/* Times up to an hour, so that adding them to a time can't overflow */
		if (!strcmp(key, "hold") && ok) {
			hold = strtol(a, &end, 10);
			ok = hold > 0 && hold <= 3600000 && !*end;
		} else if (!strcmp(key, "launch") && ok) {
			launch = strtol(a, &end, 10);
			ok = launch >= 0 && launch <= 3600000 && !*end;
		} else if (!strcmp(key, "uclamp") && ok && !uclamp) {
			/* Digits with at most one point, as the kernel reads it */
			ok = strspn(a, "0123456789.") == strlen(a) && a[0] != '.' &&
			     strchr(a, '.') == strrchr(a, '.') && strtod(a, NULL) <= 100;
			uclamp = copy(a);
		} else if (!strcmp(key, "cgroup") && ok && ncgroups < MAX_ITEMS) {
			cgroups[ncgroups++] = copy(a);
		} else if (!strcmp(key, "write") && n == 4 && nfiles < MAX_ITEMS) {
			files[nfiles].path = copy(a);
			files[nfiles].boost = copy(b);
			files[nfiles++].idle = copy(c);
			ok = true;
		} else {
			ok = false;
		}
		if (!ok) {
			fprintf(stderr, "input-boost: %s:%d: not understood\n", name, nr);
			exit(1);
		}
	}
	fclose(f);
}

static int put(const char *path, const char *value)
{
	int fd = open(path, O_WRONLY | O_TRUNC | O_CLOEXEC), err = 0;

	if (fd < 0)
		return -errno;
	if (write(fd, value, strlen(value)) < 0)
		err = -errno;
	close(fd);
	return err;
}

/* Whether the cgroup's children have the cpu controller */
static bool cpu_below(const char *dir)
{
	char path[PATH_MAX], list[128], *word, *rest;
	ssize_t n = -1;
	int fd;

	snprintf(path, sizeof(path), "%s/cgroup.subtree_control", dir);
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd >= 0) {
		n = read(fd, list, sizeof(list) - 1);
		close(fd);
	}
	if (n <= 0)
		return false;
	list[n] = '\0';
	for (word = strtok_r(list, " \n", &rest); word; word = strtok_r(NULL, " \n", &rest))
		if (!strcmp(word, "cpu"))
			return true;
	return false;
}

/*
 * Writes the cgroup dir's cpu.uclamp.min, then its descendants'. The user
 * can make cgroups below their own: no more than MAX_DIRS a time.
 */
static void walk(char *dir, size_t len, const char *value)
{
	struct dirent *e;
	DIR *d;
	int n = -ENAMETOOLONG;

	if (++walked > MAX_DIRS)
		return;
	if (snprintf(dir + len, PATH_MAX - len, "/cpu.uclamp.min") < (int)(PATH_MAX - len))
		n = put(dir, value);
	dir[len] = '\0';
	if (n < 0 || !cpu_below(dir) || !(d = opendir(dir)))
		return;
	while ((e = readdir(d))) {
		if (e->d_type != DT_DIR || e->d_name[0] == '.')
			continue;
		n = snprintf(dir + len, PATH_MAX - len, "/%s", e->d_name);
		if (n > 0 && (size_t)n < PATH_MAX - len)
			walk(dir, len + n, value);
		dir[len] = '\0';
	}
	closedir(d);
}

static void set_cgroups(const char *value)
{
	char dir[PATH_MAX], file[PATH_MAX], *slash;
	int i;

	walked = 0;
	for (i = 0; uclamp && i < ncgroups; i++) {
		snprintf(dir, sizeof(dir), "%s", cgroups[i]);
		/* Ancestors first: a cgroup's value is capped by its parent's */
		for (slash = strchr(dir + 1, '/'); slash; slash = strchr(slash + 1, '/')) {
			*slash = '\0';
			if (snprintf(file, sizeof(file), "%s/cpu.uclamp.min", dir) < (int)sizeof(file))
				put(file, value);
			*slash = '/';
		}
		walk(dir, strlen(dir), value);
	}
}

static void set_files(bool boost)
{
	int i, err;

	for (i = 0; i < nfiles; i++) {
		err = put(files[i].path, boost ? files[i].boost : files[i].idle);
		if (err < 0 && !files[i].warned)
			fprintf(stderr, "input-boost: %s: %s\n", files[i].path, strerror(-err));
		files[i].warned = err < 0;
	}
}

static void add(const char *name)
{
	unsigned long ev[EV_CNT / LONG_BITS + 1] = { 0 }, abs[ABS_CNT / LONG_BITS + 1] = { 0 };
	char path[300], label[64] = "", *p;
	int fd, clock = CLOCK_MONOTONIC;

	if (strncmp(name, "event", 5) || npfd > MAX_INPUTS)
		return;
	snprintf(path, sizeof(path), "/dev/input/%s", name);
	fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return;
	ioctl(fd, EVIOCGBIT(0, sizeof(ev)), ev);
	ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(abs)), abs);
	ioctl(fd, EVIOCGNAME(sizeof(label) - 1), label);
	/* Keys, buttons and touchscreens; not switches, sensors or vibrators */
	if ((!TEST(EV_KEY, ev) && !TEST(ABS_MT_POSITION_X, abs)) ||
	    ioctl(fd, EVIOCSCLOCKID, &clock) < 0) {
		close(fd);
		return;
	}
	positions[npfd] = TEST(EV_ABS, ev);
	pfd[npfd++] = (struct pollfd){ .fd = fd };
	/* A Bluetooth device names itself: no control characters in the log */
	for (p = label; *p; p++)
		if ((unsigned char)*p < ' ' || *p == 0x7f)
			*p = '?';
	fprintf(stderr, "input-boost: %s: %s%s\n", name, label,
		positions[npfd - 1] ? " (touch)" : "");
}

static void drop(int i)
{
	close(pfd[i].fd);
	pfd[i] = pfd[--npfd];
	positions[i] = positions[npfd];
}

/*
 * Watches a cgroup directory, and the ones below it, for new cgroups. The
 * user can make cgroups below their own: no more than MAX_DIRS are watched.
 */
static void watch(char *dir, size_t len)
{
	static bool full;
	struct dirent *e;
	DIR *d;
	int wd, i, n;

	wd = inotify_add_watch(pfd[0].fd, dir, IN_CREATE | IN_ONLYDIR);
	if (wd < 0)
		return;
	for (i = 0; i < ndirs && dirs[i].wd != wd; i++)
		;
	if (i == ndirs) {
		if (ndirs == MAX_DIRS || !(dirs[ndirs].path = strdup(dir))) {
			inotify_rm_watch(pfd[0].fd, wd);
			if (!full)	/* once until there is room again */
				fprintf(stderr, "input-boost: over %d cgroups, %s not watched\n",
					ndirs, dir);
			full = true;
			return;
		}
		dirs[ndirs++].wd = wd;
		full = false;
	}
	if (!(d = opendir(dir)))
		return;
	while ((e = readdir(d))) {
		if (e->d_type != DT_DIR || e->d_name[0] == '.')
			continue;
		n = snprintf(dir + len, PATH_MAX - len, "/%s", e->d_name);
		if (n > 0 && (size_t)n < PATH_MAX - len)
			watch(dir, len + n);
		dir[len] = '\0';
	}
	closedir(d);
}

/* Watches the cgroups from scratch: at the start, and after lost events */
static void rewatch(void)
{
	char dir[PATH_MAX];
	int i;

	for (i = 0; i < ndirs; i++) {
		inotify_rm_watch(pfd[0].fd, dirs[i].wd);
		free(dirs[i].path);
	}
	ndirs = 0;
	for (i = 0; launch && i < ncgroups; i++) {
		snprintf(dir, sizeof(dir), "%s", cgroups[i]);
		watch(dir, strlen(dir));
	}
}

/* New input devices and new cgroups: returns whether a cgroup came */
static bool hotplug(void)
{
	char buf[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
	char path[PATH_MAX];
	const struct inotify_event *e;
	bool started = false, lost = false;
	ssize_t n;
	char *p;
	int i, len;

	while ((n = read(pfd[0].fd, buf, sizeof(buf))) > 0)
		for (p = buf; p < buf + n; p += sizeof(*e) + e->len) {
			e = (const struct inotify_event *)p;
			if (e->mask & IN_Q_OVERFLOW) {
				lost = true;
				continue;
			}
			if (e->wd == input_wd) {
				if (e->len)
					add(e->name);
				continue;
			}
			for (i = 0; i < ndirs && dirs[i].wd != e->wd; i++)
				;
			if (i == ndirs)
				continue;
			if (e->mask & IN_IGNORED) {	/* removed */
				free(dirs[i].path);
				dirs[i] = dirs[--ndirs];
			} else if (e->mask & IN_ISDIR && e->len) {
				len = snprintf(path, sizeof(path), "%s/%s", dirs[i].path, e->name);
				if (len > 0 && len < (int)sizeof(path))
					watch(path, len);
				started = true;
			}
		}
	/* Removed cgroups would stay in dirs[], new ones unwatched */
	if (lost) {
		fprintf(stderr, "input-boost: events lost, watching the cgroups again\n");
		rewatch();
	}
	return started;
}

/* Whether a display is lit: a DRM connector in DPMS state On, or no DRM */
static bool lit(void)
{
	char path[300], state[2];
	bool connectors = false, on = false;
	DIR *d = opendir("/sys/class/drm");
	struct dirent *e;
	int fd;

	while (d && !on && (e = readdir(d))) {
		if (!strchr(e->d_name, '-'))
			continue;	/* not cardN-CONNECTOR */
		snprintf(path, sizeof(path), "/sys/class/drm/%s/dpms", e->d_name);
		fd = open(path, O_RDONLY | O_CLOEXEC);
		if (fd < 0)
			continue;
		connectors = true;
		on = read(fd, state, 2) == 2 && !memcmp(state, "On", 2);
		close(fd);
	}
	if (d)
		closedir(d);
	return on || !connectors;
}

/*
 * Reads the events queued on every device: the time of the newest key or
 * button event, and of the newest touch.
 */
static void drain(long long *key, long long *touch)
{
	struct input_event ev[64];
	long long t, *last;
	ssize_t n;
	int i;

	for (i = npfd - 1; i > 0; i--) {
		last = positions[i] ? touch : key;
		while ((n = read(pfd[i].fd, ev, sizeof(ev))) >= (ssize_t)sizeof(*ev)) {
			t = ev[n / sizeof(*ev) - 1].input_event_sec * 1000LL +
			    ev[n / sizeof(*ev) - 1].input_event_usec / 1000;
			if (t > *last)
				*last = t;
		}
		if (n < 0 && errno != EAGAIN)
			drop(i);	/* unplugged */
	}
}

static long long now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000;
}

static void stop(int sig)
{
	(void)sig;
	quit = 1;
}

int main(int argc, char **argv)
{
	struct sigaction sa = { .sa_handler = stop };
	long long t, key, touch, end, until = 0, started = 0;
	bool boosted = false, busy = false, input, launched;
	struct timespec ts;
	sigset_t mask, run;
	struct dirent *e;
	DIR *d;
	int i;

	load(argc > 1 ? argv[1] : "/etc/input-boost.conf");

	/* SIGINT and SIGTERM arrive only inside ppoll(), so none is missed */
	sigemptyset(&mask);
	sigaddset(&mask, SIGINT);
	sigaddset(&mask, SIGTERM);
	sigprocmask(SIG_BLOCK, &mask, &run);
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGTERM, &sa, NULL);

	/* Devices that come later: hotplug, and drivers that probe late */
	pfd[0].fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	pfd[0].events = POLLIN;
	if (pfd[0].fd < 0 ||
	    (input_wd = inotify_add_watch(pfd[0].fd, "/dev/input", IN_CREATE)) < 0 ||
	    !(d = opendir("/dev/input"))) {
		fprintf(stderr, "input-boost: /dev/input: %s\n", strerror(errno));
		return 1;
	}
	while ((e = readdir(d)))
		add(e->d_name);
	closedir(d);
	rewatch();
	fprintf(stderr, "input-boost: %d inputs, uclamp.min %s, %d files, hold %ld ms, "
		"launch %ld ms (%d cgroups)\n", npfd - 1, uclamp ? uclamp : "unchanged",
		nfiles, hold, launch, ndirs);
	/* Ends a boost that a killed instance left behind */
	set_cgroups("0");
	set_files(false);

	while (!quit) {
		/* Inputs aren't polled while boosted, nor touches while ignored */
		for (i = 1; i < npfd; i++)
			pfd[i].events = !busy || (!boosted && !positions[i]) ? POLLIN : 0;
		t = until - now();
		ts.tv_sec = t > 0 ? t / 1000 : 0;
		ts.tv_nsec = t > 0 ? t % 1000 * 1000000 : 0;
		if (ppoll(pfd, npfd, busy ? &ts : NULL, &run) < 0)
			continue;	/* a signal */
		launched = pfd[0].revents && hotplug() && lit();
		if (launched)
			started = now();
		input = false;
		for (i = npfd - 1; i > 0; i--) {
			if (pfd[i].revents & (POLLERR | POLLHUP | POLLNVAL))
				drop(i);
			else if (pfd[i].revents & POLLIN)
				input = true;
		}
		t = now();
		if (busy && t < until && !input && !launched)
			continue;	/* a device or a cgroup came or went */
		key = touch = 0;
		drain(&key, &touch);
		if (touch && lit()) {
			key = key > touch ? key : touch;
			touch = 0;
		}
		end = key + hold;
		if (started && started + launch > end)
			end = started + launch;
		if (end > t) {
			/* Also reaches the cgroups made since the last time */
			set_cgroups(uclamp);
			if (!boosted)
				set_files(true);
			boosted = busy = true;
			until = end;
		} else {
			if (boosted) {
				set_cgroups("0");
				set_files(false);
			}
			/* Touches on a dark screen: ignored for a hold time */
			boosted = false;
			busy = touch + hold > t;
			until = touch + hold;
		}
	}
	set_cgroups("0");
	set_files(false);
	return 0;
}
