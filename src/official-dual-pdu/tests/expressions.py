"""Run on Linux with python3 tests/expressions.py. No network or root required."""
import ipaddress
import itertools
import pathlib
import subprocess
import tempfile
import unittest


class RuleCompilerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.binary = pathlib.Path(cls.tmp.name, "npdu")
        src = pathlib.Path(__file__).resolve().parents[1] / "src/npdu.c"
        subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-o", cls.binary, src], check=True)

    def compile(self, mode, rules):
        return subprocess.run([self.binary, mode, "-"], input=rules, text=True, capture_output=True)

    @staticmethod
    def match_graph(output, proto, port, addr):
        chains = {}
        for line in output.splitlines():
            tokens = line.split()
            if tokens[:1] == ["-A"]:
                chains.setdefault(tokens[1], []).append(tokens[2:])
        mark = 0

        def visit(chain):
            nonlocal mark
            for args in chains[chain]:
                if "-p" in args and args[args.index("-p") + 1] != proto:
                    continue
                if "-d" in args and addr not in ipaddress.ip_network(args[args.index("-d") + 1], strict=False):
                    continue
                if "--dports" in args:
                    ranges = [s.split(":") for s in args[args.index("--dports") + 1].split(",")]
                    if not any(int(r[0]) <= port <= int(r[-1]) for r in ranges):
                        continue
                if "--mark" in args and mark == 0:  # ! --mark 0/MASK in NPDU_PICK
                    continue
                jump = "-g" if "-g" in args else "-j"
                target = args[args.index(jump) + 1]
                if target == "RETURN":
                    return
                if target == "CONNMARK":
                    mark = 1 if chain == "NPDU_ONE" else 2
                    continue
                visit(target)
                if jump == "-g":
                    return
        visit("NPDU_PICK")
        return mark

    def test_short_circuit_and_order(self):
        policy = ("expr 2 NOT (ip in 2001:db8::/32 OR proto eq udp) AND port in 440-445,1935 "
                  "OR proto eq udp AND port ne 443\n"
                  "expr 1 port ne 444\n"
                  "expr 2 proto eq tcp\n")
        for fam, address in [(4, "1.1.1.1"), (6, "2001:db8::1"), (6, "2001::1")]:
            addr = ipaddress.ip_address(address)
            rules = self.compile("v" + str(fam), policy)
            self.assertEqual(rules.returncode, 0, rules.stderr)
            for proto, port in itertools.product(["tcp", "udp", "ipv6-icmp" if fam == 6 else "icmp"], [80, 443, 444, 1935, 4444]):
                l4 = proto in ("tcp", "udp")
                first = ((address != "2001:db8::1" and proto != "udp" and l4 and (440 <= port <= 445 or port == 1935))
                         or (proto == "udp" and port != 443))
                second = not (l4 and port == 444)
                want = 2 if first or (not second and proto == "tcp") else 1
                self.assertEqual(self.match_graph(rules.stdout, proto, port, addr), want, (address, proto, port))

    def test_domains(self):
        rules = "domain 1 Example.COM\nexpr 2 domain suffix app.example.com OR NOT domain glob edge-?.example.com\n"
        dns = self.compile("dns", rules)
        self.assertEqual(dns.returncode, 0, dns.stderr)
        parent, child = dns.stdout.strip().splitlines()
        self.assertTrue(child.endswith("," + parent.split("/")[-1]))
        self.assertEqual(self.compile("sets", rules).stdout.count(" inet6 "), 4)
        patterns = self.compile("patterns", rules).stdout.splitlines()
        self.assertEqual([p.split()[0] for p in patterns], ["glob", "seen"])
        warm = self.compile("seed", rules).stdout.splitlines()
        self.assertEqual([p.split()[:2] for p in warm[:2]], [["suffix", "example.com"], ["suffix", "app.example.com"]])
        self.assertEqual(warm[2:], patterns)
        self.assertIn("! --match-set " + patterns[1].split()[2], self.compile("v4", rules).stdout)

    def test_seed_concrete_domain_operands(self):
        policy = "\n".join("expr 2 domain " + term for term in
                           ["contains ip.cn", "contains ip", "contains .example.com",
                            "glob *.test.net", "glob my.test.net", "contains 192.0.2.1"])
        self.assertEqual(self.compile("seed-names", policy).stdout.splitlines(), ["ip.cn", "my.test.net"])

    def test_validation(self):
        for expr in ["port in 0", "port in 445-443", "proto eq tcp OR", "NOT (port eq 80", "ip in ::/129",
                     "domain glob foo/bar", "country eq ZZ", "site in missing", "port eq 443 proto eq udp"]:
            error = self.compile("check", "expr 2 " + expr + "\n")
            self.assertNotEqual(error.returncode, 0, expr)
            self.assertTrue(error.stderr, expr)


if __name__ == "__main__":
    unittest.main()
