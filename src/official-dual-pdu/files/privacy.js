(function() {
'use strict';

var storageKey = 'dual-pdp.hide-addresses';
var addressTokens = /(?:[a-f\d]{2}-){5}[a-f\d]{2}|[a-f\d:.]*:[a-f\d:.]*:[a-f\d:.]*|(?:(?:\d{1,3}|\*)\.){3}(?:\d{1,3}|\*)/gi;

function maskToken(token) {
	// Preserve trailing punctuation in a device name or a status message.
	var value = token.replace(/\.+$/, '');
	var tail = token.slice(value.length);
	if (/^(?:[a-f\d]{2}([:-]))(?:[a-f\d]{2}\1){4}[a-f\d]{2}$/i.test(value)) {
		var separator = value[2];
		return value.slice(0, 8) + separator + ['••','••','••'].join(separator) + tail;
	}
	if (value.indexOf(':') < 0) {
		var octets = value.split('.');
		if (octets.length === 4 && octets.every(function(o) { return o === '*' || (/^\d{1,3}$/.test(o) && Number(o) <= 255); }))
			return octets[0] + '.' + octets[1] + '.•••.•••' + tail;
		return token;
	}
	try {
		var canonical = new URL('http://[' + value + ']/').hostname.slice(1, -1);
		var halves = canonical.split('::');
		var prefix = halves[0] ? halves[0].split(':') : [];
		if (halves.length === 2) {
			var suffix = halves[1] ? halves[1].split(':') : [];
			prefix = prefix.concat(Array(8 - prefix.length - suffix.length).fill('0'), suffix);
		}
		return prefix.slice(0, 4).join(':') + ':…' + tail;
	} catch (_) {
		return token;
	}
}

function eye() {
	var ns = 'http://www.w3.org/2000/svg';
	var icon = document.createElementNS(ns, 'svg');
	icon.setAttribute('viewBox', '0 0 24 24');
	icon.setAttribute('aria-hidden', 'true');
	['M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Z',
	 'M15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z','M3 3l18 18'].forEach(function(d) {
		var line = document.createElementNS(ns, 'path');
		line.setAttribute('d', d);
		icon.appendChild(line);
	});
	return icon;
}

window.createNradioPrivacy = function(form, buttons, repaint) {
	let hidden = false;
	try { hidden = localStorage.getItem(storageKey) === '1'; } catch (_) {}

	function format(value) {
		return hidden && typeof value === 'string' ? value.replace(addressTokens, maskToken) : value;
	}
	function syncFields() {
		for (const input of form.querySelectorAll('input:not([type]), input[type="text"], textarea')) {
			const raw = input.value || input.placeholder || '';
			const display = format(raw);
			let wrapper = input.parentElement;
			if (!wrapper.classList.contains('nd-private-field')) {
				if (raw === display) continue;
				wrapper = document.createElement('span');
				wrapper.className = 'nd-private-field';
				input.before(wrapper);
				wrapper.append(input);
				const mirror = document.createElement('span');
				mirror.setAttribute('aria-hidden', 'true');
				wrapper.append(mirror);
			}
			wrapper.classList.toggle('nd-masked', display !== raw);
			wrapper.lastElementChild.textContent = display === raw ? '' : display;
		}
	}
	function syncButtons() {
		for (const button of buttons) {
			button.setAttribute('aria-pressed', String(hidden));
			button.title = hidden ? '显示完整地址' : '隐藏地址后半段';
		}
	}
	for (const button of buttons) {
		button.append(eye());
		button.addEventListener('click', function() {
			hidden = !hidden;
			try { localStorage.setItem(storageKey, hidden ? '1' : '0'); } catch (_) {}
			syncButtons();
			syncFields();
			repaint();
		});
	}
	for (const event of ['input', 'change', 'click', 'focusout']) {
		form.addEventListener(event, () => queueMicrotask(syncFields));
	}
	syncButtons();
	return {format, syncFields, get hidden() { return hidden; }};
};
})();
