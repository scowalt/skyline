import { describe, expect, test } from "bun:test";
import { parseIdent } from "../src/ident";

describe("parseIdent", () => {
  test.each([
    ["UA123", "UA", "123", "UA123"],
    ["ua 123", "UA", "123", "UA123"],
    [" UAL123 ", "UAL", "123", "UAL123"],
    ["B6 1234", "B6", "1234", "B61234"],
    ["DL0042", "DL", "42", "DL42"],
    ["U2 8001", "U2", "8001", "U28001"],
  ])("%p parses", (raw, airline, number, normalized) => {
    expect(parseIdent(raw)).toEqual({ airline, number, normalized });
  });

  test.each(["", "123", "UA", "U", "UA12345", "UA-123", "12 345", "UA0"])("%p is rejected", (raw) => {
    expect(parseIdent(raw)).toBeNull();
  });
});
