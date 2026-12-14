// What families using Porch say, lightly edited. The first one also shows on the home page.

export type Testimonial = {
  id: string;
  paragraphs: string[];
  name: string;
  place: string;
};

export const testimonials: Testimonial[] = [
  {
    id: "robert",
    paragraphs: [
      "Mom used Porch to call me tonight because she was confused about a possible appointment on Monday. What was really encouraging was that she recognized something didn’t quite make sense, called me on her own to check, and felt reassured afterward. She was engaged and responsive the whole time we talked.",
      "It’s a great example of how Porch is helping her keep some of her independence!",
    ],
    name: "Robert",
    place: "Fremont, CA",
  },
];
