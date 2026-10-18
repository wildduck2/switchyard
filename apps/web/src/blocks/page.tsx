/**
 * The column every page sits in.
 *
 * One maximum width and one gutter, in one place, so the catalog, a course, a lesson and the
 * sandbox all begin and end on the same two edges and nothing shifts sideways on the way between
 * them. A page adds its own `flex`, its gaps and its vertical padding; it does not set a width.
 */
export const PAGE = "mx-auto w-full max-w-6xl px-5 md:px-8"
